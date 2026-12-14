import hashlib
from pathlib import Path
import tempfile
import unittest
from validate import digest, source_status, vm_status

GOOD = '12:00:00 HARNESS-CHECK: PASS live network is off for the install\n12:00:00 GRAPHITE-INSTALL-TIMING: method=image total=120s steps 1:1s\n12:00:01 RESULT: PASS (all-done=True, failures=0)\n'

class Tests(unittest.TestCase):
    def test_source_pass(self): self.assertEqual(source_status(0, 'ok all'), 'PASS')
    def test_source_failure(self): self.assertEqual(source_status(1, 'ok first'), 'FAIL')
    def test_source_skips(self): self.assertEqual(source_status(0, 'skip helper root checks'), 'PASS_WITH_SKIPS')
    def test_vm_pass(self): self.assertEqual(vm_status(0, GOOD, 'image-offline'), 'PASS')
    def test_vm_offline_evidence(self): self.assertEqual(vm_status(0, '\n'.join(GOOD.splitlines()[1:]), 'image-offline'), 'INCOMPLETE_OFFLINE_EVIDENCE')
    def test_vm_exit(self): self.assertEqual(vm_status(1, GOOD, 'image'), 'FAIL')
    def test_vm_missing_result(self): self.assertEqual(vm_status(0, 'install OK', 'image'), 'FAIL')
    def test_vm_missing_timing(self): self.assertEqual(vm_status(0, GOOD.splitlines()[-1], 'image'), 'INCOMPLETE_NO_TIMING')
    def test_vm_fallback(self): self.assertEqual(vm_status(0, GOOD.replace('method=image','method=network'), 'image'), 'FAIL_METHOD_MISMATCH')
    def test_vm_network(self): self.assertEqual(vm_status(0, GOOD.replace('method=image','method=network'), 'network'), 'PASS')
    def test_digest(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d)/'test'; p.write_bytes(b'Graphite')
            self.assertEqual(digest(p), hashlib.sha256(b'Graphite').hexdigest())

if __name__ == '__main__': unittest.main()
