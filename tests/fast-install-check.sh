#!/usr/bin/env bash
# Offline fast install (docs/fast-install.md): image build cleanup, image verification + fallback
# logic in graphite-iso-install, the GUI backend's offline rule, and the harness switch.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
fail=0; ok() { echo "ok   $*"; }; bad() { echo "FAIL $*"; fail=1; }
I=graphite/bin/graphite-iso-install
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

# 1. one base package list: base.txt == the installer's built-in fallback list
want=$(sed -e 's/#.*//' -e '/^[[:space:]]*$/d' graphite/packages/base.txt | tr '\n' ' ')
have=$(sed -n 's/^BASE_PKGS=(\(.*\))$/\1/p' "$I" | head -1)
[[ "${want% }" == "$have" ]] && ok "base.txt matches the installer's fallback list" || bad "base list differs: '$want' vs '$have'"
grep -q 'graphite/packages/base.txt' tools/build-image.sh && ok "image build uses base.txt" || bad "build-image.sh does not read base.txt"
# base.txt is read line by line (mapfile) and each line goes to pacstrap as one argument, so every
# non-comment line must hold exactly one package name (no spaces/tabs). Comments and blank lines are fine.
multi=$(awk '{ sub(/#.*/, ""); if ($0 ~ /[^[:space:]][[:space:]]+[^[:space:]]/) printf "line %d: %s; ", NR, $0 }' graphite/packages/base.txt)
[[ -z $multi ]] && ok "base.txt: one package per line (no multi-package lines)" || bad "base.txt has lines with more than one package: $multi"
grep -q 'graphite-agent-model graphite-agent-voice-model graphite-gaming' tools/build-image.sh && ok "agent models pre-installed in the image" || bad "models not in the image"
grep -q 'already in the install image' graphite/bin/graphite-iso-install && ok "installer skips the ISO-repo model install when the image has them" || bad "installer re-installs the models"
grep -q 'pacman -r "$ROOT" -Qkq' tools/build-image.sh && ok "image build fails if pacman -Qk finds missing files" || bad "no pacman -Qk gate in the image build"
grep -q "uncompressed@name(graphite-root.sfs)" build.sh && ok "live squashfs stores the image uncompressed (no 10 h xz pass)" || bad "image still xz-compressed twice"
grep -q -- '-exclude-file /tmp/graphite-desktop-exclude' graphite/bin/graphite-iso-install && grep -q 'pacman -Rs --dbonly --noscriptlet' graphite/bin/graphite-iso-install && ok "desktop profile: gaming/dev files skipped at copy, db entries dropped" || bad "desktop profile path"
grep -q "mkinitcpio -p" graphite/bin/graphite-iso-install && grep -q 'for p in /etc/mkinitcpio.d/\*.preset' graphite/bin/graphite-iso-install && ok "initramfs: every preset, in parallel, one chroot" || bad "mkinitcpio parallel"

# 1b. desktop profile trimming: pacman rejects --nosave (-n) together with --dbonly
# ("invalid option: '--nosave' and '--dbonly' may not be used together"), which broke the live
# QEMU E2E --profile desktop install at step 8/12. Check every pacman removal in the installer.
pac_conflict=$(python3 - "$I" <<'PY'
import re, shlex, sys
bad = []
for no, line in enumerate(open(sys.argv[1]), 1):
    code = line.split("#", 1)[0] if not line.lstrip().startswith("#") else ""
    for seg in re.split(r"\|\||&&|[;|]", code):
        try:
            toks = shlex.split(seg)
        except ValueError:
            toks = seg.split()
        if "pacman" not in toks:
            continue
        args = toks[toks.index("pacman") + 1:]
        remove = dbonly = nosave = False
        for a in args:
            if a == "--remove":
                remove = True
            elif a == "--dbonly":
                dbonly = True
            elif a == "--nosave":
                nosave = True
            elif re.fullmatch(r"-[A-Za-z]+", a):
                remove = remove or "R" in a
                nosave = nosave or "n" in a
        if remove and dbonly and nosave:
            bad.append(f"line {no}: {line.strip()}")
print("\n".join(bad))
PY
)
[[ -z $pac_conflict ]] && ok "graphite-iso-install: no pacman removal combines --nosave (-n) with --dbonly" || bad "pacman --nosave + --dbonly (rejected by pacman): $pac_conflict"
trim=$(grep -E '^[[:space:]]*achroot "\$MNT" pacman -R[^|]*graphite-gaming graphite-dev' "$I" | grep -- '--dbonly' | sed 's/^[[:space:]]*//')
[[ $trim == 'achroot "$MNT" pacman -Rs --dbonly --noscriptlet --noconfirm graphite-gaming graphite-dev >/dev/null || die "could not remove graphite-gaming/graphite-dev"' ]] && ok "desktop profile: db-only trim is 'pacman -Rs --dbonly --noscriptlet --noconfirm graphite-gaming graphite-dev'" || bad "desktop profile db-only trim command: '$trim'"
[[ $(grep -cE 'pacman -Rns --noconfirm graphite-gaming graphite-dev' "$I") -eq 1 ]] && ok "desktop profile fallback (files copied) still removes with 'pacman -Rns'" || bad "desktop profile fallback removal changed"

# 2. image build strips per-machine secrets and IDs
R=$T/root; mkdir -p "$R"/{etc/pacman.d/gnupg,etc/nvme,etc/iscsi,etc/ssh,var/cache/pacman/pkg,var/lib/pacman/sync,var/log,var/cache/ldconfig,var/lib/systemd,boot,home/x,root,usr/bin}
for f in etc/machine-id etc/pacman.d/gnupg/secring etc/nvme/hostid etc/nvme/hostnqn etc/iscsi/initiatorname.iscsi etc/brlapi.key \
         etc/ssh/ssh_host_ed25519_key var/cache/pacman/pkg/a.pkg.tar.zst var/lib/pacman/sync/core.db var/log/pacman.log \
         var/cache/ldconfig/aux-cache var/lib/systemd/random-seed boot/initramfs-linux.img home/x/f root/.bash_history; do echo x > "$R/$f"; done
echo k > "$R/boot/vmlinuz-linux"; echo u > "$R/boot/intel-ucode.img"; echo b > "$R/usr/bin/keep"
bash tools/build-image.sh --clean "$R"
left=$(cd "$R" && find . -type f | sort | tr '\n' ' ')
[[ $left == "./boot/intel-ucode.img ./boot/vmlinuz-linux ./usr/bin/keep " ]] && ok "image cleanup leaves only system files (kernel, microcode kept)" || bad "image cleanup left: $left"
[[ ! -e $R/etc/pacman.d/gnupg ]] && ok "no pacman keyring (master key) in the image" || bad "keyring left in the image"
# package-owned paths survive the cleanup (run 7: /var/log/old/ was deleted, pacman -Qk filesystem failed)
R2=$T/root2; mkdir -p "$R2"/{var/log/old,var/log/journal,var/log/junkdir,root,etc}; echo x > "$R2/var/log/pacman.log"; echo x > "$R2/var/log/btmp"; echo x > "$R2/etc/machine-id"
printf '%s/var/log/\n%s/var/log/old/\n%s/var/log/journal/\n%s/var/log/btmp\n%s/root/\n' "$R2" "$R2" "$R2" "$R2" "$R2" > "$T/owned"
GRAPHITE_IMAGE_OWNED_LIST=$T/owned bash tools/build-image.sh --clean "$R2"
[[ -d $R2/var/log/old && -d $R2/var/log/journal && -f $R2/var/log/btmp && ! -e $R2/var/log/pacman.log && ! -e $R2/var/log/junkdir && ! -e $R2/etc/machine-id ]] && ok "cleanup keeps package-owned paths (owned list in pacman -r ROOT-prefixed format), removes unowned ones" || bad "owned-path cleanup: $(cd "$R2" && find . | sort | tr '\n' ' ')"
# trailing slash on ROOT, regex metacharacters in the path
R3="$T/ro.ot[1]"; mkdir -p "$R3/var/log/old" "$R3/var/log/junk"; printf '%s/var/log/old/\n' "$R3" > "$T/owned3"
GRAPHITE_IMAGE_OWNED_LIST=$T/owned3 bash tools/build-image.sh --clean "$R3/"
[[ -d $R3/var/log/old && ! -e $R3/var/log/junk ]] && ok "owned list: ROOT with trailing slash and regex characters handled" || bad "prefix edge cases: $(cd "$R3" && find . | sort | tr '\n' ' ')"
grep -qF 'strip_root "$ROOT" | sort -u) <(pacman -r "$ROOT" -Qlq "${KEEP[@]}" | strip_root "$ROOT"' tools/build-image.sh && ok "desktop-exclude list strips the ROOT prefix from pacman -r -Qlq" || bad "desktop-exclude list still keeps the ROOT prefix"

# 3. image_check: verified / damaged / missing (function taken from the installer)
sed -n '/^image_check() {/,/^}/p' "$I" > "$T/ic.sh"
[[ -s $T/ic.sh ]] || bad "image_check not found"
D=$T/img; mkdir -p "$D"; head -c 300000 /dev/urandom > "$D/graphite-root.sfs"; (cd "$D" && sha256sum graphite-root.sfs > graphite-root.sfs.sha256)
mkdir -p "$T/bin"; printf '#!/bin/sh\nexit 0\n' > "$T/bin/unsquashfs"; chmod +x "$T/bin/unsquashfs"
run_ic() { PATH="$T/bin:$PATH" IMAGE_SFS="$D/graphite-root.sfs" bash -c "source '$T/ic.sh'; image_check"; }
run_ic >/dev/null && ok "image_check accepts a matching sha256" || bad "image_check rejected a good image"
printf 'x' | dd of="$D/graphite-root.sfs" bs=1 seek=1000 conv=notrunc 2>/dev/null
o=$(run_ic) && bad "image_check accepted a damaged image" || { [[ $o == *damaged* ]] && ok "image_check rejects a damaged image" || bad "damaged image message: $o"; }
rm -f "$D/graphite-root.sfs"
o=$(run_ic) && bad "image_check accepted a missing image" || { [[ $o == *"no install image"* ]] && ok "image_check reports a missing image" || bad "missing image message: $o"; }

# 4. order and fallback in the installer
lc=$(grep -n 'if why=$(image_check)' "$I" | cut -d: -f1); lp=$(grep -n '^step "Partitioning' "$I" | cut -d: -f1)
[[ -n $lc && -n $lp && $lc -lt $lp ]] && ok "image verified before the disk is touched" || bad "image check not before partitioning ($lc/$lp)"
grep -q 'falling back to the network install' "$I" && grep -q 'METHOD=network; fi' "$I" && ok "bad/missing image falls back to the network install" || bad "no automatic fallback"
grep -q -- '--network-install) NETWORK_INSTALL=1' "$I" && ok "--network-install flag" || bad "no --network-install flag"
awk '/^if \[\[ \$METHOD == network \]\]; then$/{f=1} f&&/net_ok \|\| die/{print; exit}' "$I" | grep -q . && ok "internet required only for the network method" || bad "net check still blocks image installs"
grep -q 'ARGS+=(--no-packages)' "$I" && ok "image install: install.sh configures only (no pacman sync)" || bad "image install still syncs packages"
for k in 'pacman-key --init' 'systemd-machine-id-setup' 'nvme gen-hostnqn' 'iscsi-iname' 'mcookie'; do
  sed -n '/^install_image() {/,/^}/p' "$I" | grep -qF "$k" && ok "image install regenerates: $k" || bad "image install misses $k"
done
grep -q "image /boot staging directory" "$I" && grep -q 'no machine-id generated' "$I" && ok "verify_install checks machine-id + keyring" || bad "verify_install not extended"
grep -q 'Type the disk name' "$I" && grep -q 'is the drive this live system booted from' "$I" && ok "disk confirmation + boot-USB refusal intact" || bad "disk safety checks changed"
grep -q 'SigLevel = Required' "$I" && ok "signed [graphite] policy intact" || bad "SigLevel Required missing"

# 5. GUI backend: offline is fine with an image, not for method=network
G=graphite/bin/graphite-installer; GD=$T/gi; mkdir -p "$GD"; mkdir -p "$T/img2"; : > "$T/img2/graphite-root.sfs"; echo 0 > "$T/img2/graphite-root.sfs.sha256"
printf 'disk=/dev/null\nuser=tester\npassword=x\nluks=12345678\nmethod=image\n' > "$GD/answers"
o=$(GRAPHITE_INSTALLER_DIR=$GD GRAPHITE_IMAGE_DIR=$T/img2 GRAPHITE_NET_CHECK_HOST=offline.invalid bash $G check 2>&1)
[[ $o != *"No internet"* ]] && ok "GUI: no internet needed for an image install" || bad "GUI blocks offline image install: $o"
sed -i 's/^method=.*/method=network/' "$GD/answers"
o=$(GRAPHITE_INSTALLER_DIR=$GD GRAPHITE_IMAGE_DIR=$T/img2 GRAPHITE_NET_CHECK_HOST=offline.invalid bash $G check 2>&1)
[[ $o == *"No internet"* ]] && ok "GUI: network method still needs internet" || bad "GUI network method offline: $o"
o=$(GRAPHITE_INSTALLER_DIR=$GD GRAPHITE_IMAGE_DIR=$T/none bash $G defaults 2>&1)
[[ $o == *method=network* ]] && ok "GUI: defaults to network when the ISO has no image" || bad "defaults: $o"
grep -q 'args+=(--network-install)' $G && ok "GUI passes --network-install" || bad "GUI method not passed"

# 6. squashfs round trip, one check per property. unsquashfs restores ownership, setuid/setgid bits and
# security.* xattrs (file capabilities, e.g. newuidmap's cap_setuid) only when it runs as root: as any other
# user it clears 06000 on purpose (squashfs-tools unsquashfs.c set_attributes). The installer always runs
# it as root (graphite-iso-install re-execs itself with sudo), so those checks run as root or via sudo -n,
# and say SKIP with the reason when neither is available. Same compression flags as tools/build-image.sh.
mk=$(grep -m1 '^mksquashfs ' tools/build-image.sh); un=$(grep -m1 'unsquashfs -f -d "\$MNT"' "$I")
[[ $mk == *"-comp zstd"* && $mk != *-no-xattrs* ]] && ok "image build: zstd squashfs that keeps xattrs (no -no-xattrs)" || bad "image build mksquashfs flags: $mk"
[[ -n $un && $un != *-no-xattrs* && $un != *-user-xattrs* ]] && ok "installer: unsquashfs restores all xattrs (no -no-xattrs/-user-xattrs)" || bad "installer unsquashfs flags: ${un:-not found}"
grep -q '^\[\[ \$EUID -eq 0 \]\] || exec sudo' "$I" && ok "installer runs as root (so unsquashfs keeps setuid, owners, capabilities)" || bad "installer no longer forces root"
if command -v mksquashfs >/dev/null && command -v unsquashfs >/dev/null; then
  SQF=(-comp zstd -Xcompression-level 19 -b 1M -noappend -no-progress)
  if ((EUID == 0)); then SU=(); sq_root=1; elif command -v sudo >/dev/null && sudo -n true 2>/dev/null; then SU=(sudo -n); sq_root=1; else SU=(); sq_root=0; fi
  echo "info squashfs-tools: $(mksquashfs -version 2>&1 | head -1); uid $EUID; root steps: $( ((sq_root)) && echo "${SU[*]:-as root}" || echo unavailable)"
  S=$T/sq; mkdir -p "$S/usr/bin" "$S/etc"; echo hi > "$S/usr/bin/t"; chmod 4755 "$S/usr/bin/t"; ln -s t "$S/usr/bin/l"
  # 6a compression
  if o=$(mksquashfs "$S" "$T/x.sfs" "${SQF[@]}" 2>&1); then
    c=$(unsquashfs -s "$T/x.sfs" 2>&1 | sed -n 's/^Compression //p')
    [[ $c == zstd ]] && ok "squashfs: mksquashfs -comp zstd works (superblock: $c)" || bad "squashfs compression: expected zstd, superblock says '${c:-?}'"
  else bad "squashfs: mksquashfs -comp zstd failed: $(tail -n 3 <<<"$o")"; fi
  # 6b what the image stores (independent of who extracts it)
  l=$(unsquashfs -lln "$T/x.sfs" 2>&1)
  grep -q '^-rwsr-xr-x .* squashfs-root/usr/bin/t$' <<<"$l" && ok "squashfs: image stores the setuid mode (-rwsr-xr-x)" || bad "squashfs stored mode: expected -rwsr-xr-x, got '$(grep 'usr/bin/t$' <<<"$l")'"
  grep -q '^l.* squashfs-root/usr/bin/l -> t$' <<<"$l" && ok "squashfs: image stores the symlink (l -> t)" || bad "squashfs stored symlink: got '$(grep 'usr/bin/l' <<<"$l")'"
  # 6c extraction as the current user
  mkdir -p "$T/out"
  if o=$(unsquashfs -f -d "$T/out" -no-progress "$T/x.sfs" 2>&1); then
    [[ $(cat "$T/out/usr/bin/t" 2>/dev/null) == hi ]] && ok "squashfs: unsquashfs extracts (exit 0, content intact)" || bad "squashfs extraction: content of usr/bin/t is '$(cat "$T/out/usr/bin/t" 2>&1)'"
  else bad "squashfs: unsquashfs exit $? as uid $EUID: $(tail -n 3 <<<"$o")"; fi
  # 6d symlink after extraction
  [[ -L $T/out/usr/bin/l && $(readlink "$T/out/usr/bin/l") == t ]] && ok "squashfs: symlink extracted (l -> t)" || bad "squashfs symlink: expected symlink -> t, got '$(stat -c '%F %N' "$T/out/usr/bin/l" 2>&1)'"
  # 6e mode after extraction as the current user
  m=$(stat -c %a "$T/out/usr/bin/t" 2>&1)
  if ((EUID == 0)); then [[ $m == 4755 ]] && ok "squashfs: setuid kept extracting as root (4755)" || bad "squashfs mode as root: expected 4755, got $m"
  else [[ $m == 755 ]] && ok "squashfs: non-root unsquashfs clears setuid as designed (4755 stored, 755 extracted)" || bad "squashfs mode as uid $EUID: expected 755 (setuid cleared for non-root), got $m"; fi
  # 6f root extraction, as the installer does it: setuid + root owner, file capability, user xattr
  if ((sq_root)); then
    R=$T/rsq; mkdir -p "$R/usr/bin" "$T/rout"; echo hi > "$R/usr/bin/t"; echo hi > "$R/usr/bin/c"
    # chown clears setuid and capabilities, so set them after it; cap_net_raw+ep as a raw v2 security.capability
    "${SU[@]}" chown 0:0 "$R/usr/bin/t" "$R/usr/bin/c" && "${SU[@]}" chmod 4755 "$R/usr/bin/t" && "${SU[@]}" chmod 755 "$R/usr/bin/c"
    CAP='import os,struct,sys; v=struct.pack("<5I",0x02000001,1<<13,0,0,0)'
    "${SU[@]}" python3 -c "$CAP; os.setxattr(sys.argv[1],'security.capability',v); os.setxattr(sys.argv[1],'user.graphite',b'1')" "$R/usr/bin/c" 2>/dev/null && xa=1 || xa=0
    if o=$("${SU[@]}" mksquashfs "$R" "$T/r.sfs" "${SQF[@]}" 2>&1) && o=$("${SU[@]}" unsquashfs -f -d "$T/rout" -no-progress "$T/r.sfs" 2>&1); then
      m=$(stat -c '%a %u:%g' "$T/rout/usr/bin/t" 2>&1)
      [[ $m == "4755 0:0" ]] && ok "squashfs: root extraction keeps setuid + root owner (4755 0:0)" || bad "squashfs root extraction: expected '4755 0:0', got '$m'"
      if ((xa)); then
        "${SU[@]}" python3 -c "$CAP; sys.exit(os.getxattr(sys.argv[1],'security.capability')!=v)" "$T/rout/usr/bin/c" 2>/dev/null && ok "squashfs: file capability (security.capability cap_net_raw+ep) survives the round trip" || bad "squashfs: file capability lost in the round trip"
        "${SU[@]}" python3 -c "import os,sys; sys.exit(os.getxattr(sys.argv[1],'user.graphite')!=b'1')" "$T/rout/usr/bin/c" 2>/dev/null && ok "squashfs: user xattr survives the round trip" || bad "squashfs: user xattr lost in the round trip"
      else echo "skip squashfs xattr/capability round trip (this filesystem at $T refused security.capability or user.* xattrs)"; fi
    else bad "squashfs root round trip failed: $(tail -n 3 <<<"$o")"; fi
    "${SU[@]}" rm -rf "$R" "$T/rout" "$T/r.sfs"
  else echo "skip squashfs root extraction (setuid + owner, file capabilities, xattrs): not root and no passwordless sudo; the installer runs unsquashfs as root"; fi
else echo "skip squashfs round trip (squashfs-tools not installed here; the VM test covers it)"; fi

# 7. build + harness wiring
grep -q 'tools/build-image.sh' build.sh && grep -q 'GRAPHITE_NO_IMAGE' build.sh && ok "build.sh builds the image (GRAPHITE_NO_IMAGE=1 opts out)" || bad "build.sh wiring"
grep -q '^squashfs-tools$' packages.x86_64 && ok "live ISO has squashfs-tools (unsquashfs)" || bad "squashfs-tools missing from packages.x86_64"
python3 -c "import sys; sys.path.insert(0,'tests'); import harness_lib as h; a=h.parse_harness_args(['x.iso','--install-method','network']); assert a.install_method=='network'; assert h.parse_harness_args(['x.iso']).install_method=='image'" && ok "harness --install-method" || bad "harness --install-method"
grep -q 'GRAPHITE_TEST_METHOD' tests/autoinstall.sh && grep -q -- '--network-install --disk' tests/autoinstall.sh && ok "autoinstall: method switch + offline preflight forces the network method" || bad "autoinstall wiring"
((fail)) && { echo "fast-install-check: FAIL"; exit 1; }
echo "fast-install-check: all passed"
