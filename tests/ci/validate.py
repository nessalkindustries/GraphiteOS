#!/usr/bin/env python3
"""Read-only validation orchestrator; guest disk only, never publishes anything."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time

ISOS = {
    '2026.12.14': ('1ae6ab94eb76256f59ad2027a32ebb686d04ce5360ddbcad59a9bff66ecc27e3', 8641968128),
    '2026.12.12': ('5527393df955530db4a4c07f055432173855f4179780fbbd348819e226965967', 4538269696),
}
SOURCE_TESTS = (
    'ci-check.sh', 'shellcheck-check.sh', 'harness-check.sh', 'fast-install-check.sh',
    'installer-disk-check.sh', 'installer-verify-check.sh', 'gpu-check.sh',
    'hw-matrix-check.sh', 'update-preflight-check.sh', 'update-recovery-check.sh',
    'update-snapshot-check.sh', 'iso-sign-check.sh', 'agent-check.sh',
)
SKIP = re.compile(r'^\s*skip(?:ped)?\b', re.I | re.M)
PASS = re.compile(r'^\d\d:\d\d:\d\d RESULT: PASS \(all-done=True, failures=0\)\s*$', re.M)
TIMING = re.compile(r'(?:NESSALK|GRAPHITE)-INSTALL-TIMING: method=(\w+) total=(\d+)s steps[^\r\n]*')


def digest(path):
    h = hashlib.sha256()
    with path.open('rb') as f:
        for data in iter(lambda: f.read(1024 * 1024), b''):
            h.update(data)
    return h.hexdigest()


def source_status(rc, output):
    if rc != 0:
        return 'FAIL'
    return 'PASS_WITH_SKIPS' if SKIP.search(output) else 'PASS'


def vm_status(rc, result, method):
    if rc != 0 or not PASS.search(result):
        return 'FAIL'
    timings = list(TIMING.finditer(result))
    if not timings:
        return 'INCOMPLETE_NO_TIMING'
    expected = 'network' if method == 'network' else 'image'
    if any(x.group(1) != expected for x in timings):
        return 'FAIL_METHOD_MISMATCH'
    if method == 'image-offline' and 'HARNESS-CHECK: PASS live network is off for the install' not in result:
        return 'INCOMPLETE_OFFLINE_EVIDENCE'
    return 'PASS'


def report(output, data):
    output.mkdir(parents=True, exist_ok=True)
    (output / 'summary.json').write_text(json.dumps(data, indent=2) + '\n')
    print(json.dumps(data, indent=2), flush=True)
    if os.environ.get('GITHUB_STEP_SUMMARY'):
        with open(os.environ['GITHUB_STEP_SUMMARY'], 'a') as f:
            f.write('### Nessalk validation\n\n```json\n' + json.dumps(data, indent=2) + '\n```\n')


def source(root, output):
    results = []
    for name in SOURCE_TESTS:
        p = root / 'tests' / name
        start = time.monotonic()
        try:
            proc = subprocess.run(['bash', str(p)], cwd=root, stdout=subprocess.PIPE,
                                  stderr=subprocess.STDOUT, text=True, errors='replace', timeout=480)
            log, rc = proc.stdout, proc.returncode
        except subprocess.TimeoutExpired as e:
            log = (e.stdout or b'').decode(errors='replace') if isinstance(e.stdout, bytes) else (e.stdout or '')
            log += '\nTIMEOUT\n'
            rc = 124
        (output / (name + '.log')).write_text(log)
        results.append({'test': name, 'status': source_status(rc, log), 'returncode': rc,
                        'seconds': round(time.monotonic() - start, 1)})
        if rc != 0:
            break
    failed = any(x['status'] == 'FAIL' for x in results)
    partial = any(x['status'] == 'PASS_WITH_SKIPS' for x in results)
    report(output, {'scope': 'selected host tests, not OS or hardware validation',
                    'status': 'FAIL' if failed else 'PASS_WITH_SKIPS' if partial else 'PASS', 'tests': results,
                    'not_run': list(SOURCE_TESTS[len(results):])})
    return int(failed)


def vm(root, output, work, version, method, mode):
    data = {'scope': 'QEMU TCG virtual hardware; no physical certification', 'iso_version': version,
            'method_requested': method, 'profile': 'quick' if mode == 'quick' else 'desktop',
            'status': 'BLOCKED', 'artifact_authentication': 'pinned SHA-256 only; not independent GPG verification'}
    try:
        if version == '2026.12.12' and method != 'network':
            raise RuntimeError('Dec 12 requires network install; select network explicitly')
        work.mkdir(parents=True, exist_ok=True)
        # Conservative budget: ISO plus sparse guest disk growth, logs and temporary files.
        free = shutil.disk_usage(work).free
        data['free_bytes_before_download'] = free
        if free < 30 * 1024**3:
            raise RuntimeError('Require 30 GiB free after dependencies; use a larger or self-hosted runner')
        for cmd in ('qemu-system-x86_64', 'qemu-img', '7z', 'curl'):
            if not shutil.which(cmd):
                raise RuntimeError('Missing ' + cmd)
        for path in ('/usr/share/OVMF/OVMF_CODE_4M.fd', '/usr/share/OVMF/OVMF_VARS_4M.fd'):
            if not Path(path).is_file():
                raise RuntimeError('Missing firmware: ' + path)
        sha, size = ISOS[version]
        # Historical pre-rename ISOs (2026.12.12 / 2026.12.14) are hosted under their original filenames
        # on download.graphiteos.org until a NessalkOS ISO is published on download.nessalkos.org.
        iso = work / f'graphite-{version}-x86_64.iso'
        subprocess.run(['curl', '--fail', '--silent', '--show-error', '--location', '--proto', '=https',
                        '--proto-redir', '=https', '--max-time', '1800', '--output', str(iso),
                        'https://download.graphiteos.org/' + iso.name], check=True)
        got = digest(iso)
        data['iso_sha256'] = got
        if iso.stat().st_size != size or got != sha:
            raise RuntimeError('ISO size or SHA-256 mismatch; refusing to boot')
        harness = work / 'harness'
        env = os.environ.copy()
        env['NESSALK_HARNESS_OUT'] = str(harness)
        # No overlay, test package injection, or private test repository. Test the public ISO itself.
        cmd = [sys.executable, str(root / 'tests/qemu-install.py'), str(iso), '--profile', data['profile'],
               '--install-method', method]
        if mode == 'quick':
            cmd += ['--checks', 'core,desktop,repo,update,agent,gpu,installer']
        data['status'] = 'FAIL'
        with (output / 'console.log').open('w') as log:
            proc = subprocess.run(cmd, cwd=root, env=env, stdout=log, stderr=subprocess.STDOUT, timeout=18000)
        result = (harness / 'result.txt').read_text(errors='replace') if (harness / 'result.txt').exists() else ''
        data['returncode'] = proc.returncode
        data['status'] = vm_status(proc.returncode, result, method)
    except (OSError, RuntimeError, subprocess.SubprocessError) as exc:
        data['error'] = str(exc)
    finally:
        harness = work / 'harness'
        if harness.exists():
            for p in harness.iterdir():
                if p.is_file() and (p.suffix in ('.log', '.png', '.ppm') or p.name == 'result.txt'):
                    shutil.copy2(p, output / p.name)
        report(output, data)
    return int(data['status'] != 'PASS')


def main():
    p = argparse.ArgumentParser()
    p.add_argument('task', choices=['source', 'vm'])
    p.add_argument('--root', type=Path, required=True)
    p.add_argument('--output', type=Path, required=True)
    p.add_argument('--work', type=Path)
    p.add_argument('--version', choices=ISOS)
    p.add_argument('--method', choices=['image', 'image-offline', 'network'])
    p.add_argument('--mode', choices=['quick', 'full'])
    a = p.parse_args()
    a.root, a.output = a.root.resolve(), a.output.resolve()
    a.output.mkdir(parents=True, exist_ok=True)
    if a.task == 'source':
        return source(a.root, a.output)
    if not all((a.work, a.version, a.method, a.mode)):
        p.error('vm requires --work, --version, --method, --mode')
    return vm(a.root, a.output, a.work.resolve(), a.version, a.method, a.mode)


if __name__ == '__main__':
    sys.exit(main())
