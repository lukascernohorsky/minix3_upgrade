#!/usr/bin/env python3
"""Host fixtures for M11 evidence and artifact verification; no guest boot."""
import ast
import gzip
import hashlib
import json
from pathlib import Path
import shlex
import subprocess
import tempfile
import unittest
import os

from minix_nvme_probe import block_counters, guest_probe, require_io
from qa_minix_nvme import IMAGE, extract_image, validate_report


class NvmeEvidenceTests(unittest.TestCase):
    def test_only_named_backend_counts(self):
        before = block_counters([
            {"device": "pflash0", "stats": {"rd_bytes": 1000, "wr_bytes": 1000}},
            {"device": "nvme-disk", "stats": {"rd_bytes": 20, "wr_bytes": 10}}])
        after = block_counters([{"device": "nvme-disk",
                                 "stats": {"rd_bytes": 532, "wr_bytes": 522}}])
        self.assertEqual(require_io(before, after), {"rd_bytes": 512, "wr_bytes": 512})
        for bad in (before, {"rd_bytes": 21, "wr_bytes": 10},
                    {"rd_bytes": 20, "wr_bytes": 11},
                    {"rd_bytes": 1, "wr_bytes": 1}):
            with self.assertRaises(RuntimeError):
                require_io(before, bad)
        entry = {"device": "nvme-disk", "stats": {"rd_bytes": 0, "wr_bytes": 0}}
        for bad in ([], [entry, entry], [{"device": "nvme-disk", "stats": {"rd_bytes": -1}}],
                    [{"device": "nvme-disk", "stats": {"rd_bytes": True, "wr_bytes": 0}}]):
            with self.assertRaises(RuntimeError):
                block_counters(bad)

    def test_guest_script_is_framed_without_execution(self):
        probe = guest_probe("uefi12345678")
        subprocess.run(["sh", "-n"], input=probe, text=True, check=True)
        ast_tree = ast.parse(Path(__file__).with_name("test_minix_uefi.py").read_text())
        fn, = [node for node in ast_tree.body if isinstance(node, ast.FunctionDef)
               and node.name == "runtime_probe_checks"]
        scope = {"shlex": shlex, "CONSOLE_COMMAND_MAX": 240}
        exec(compile(ast.Module(body=[fn], type_ignores=[]), "<framing>", "exec"), scope)
        checks = scope["runtime_probe_checks"](probe, "uefi12345678", None)
        with tempfile.TemporaryDirectory() as tmp:
            for command, label, _ in checks:
                self.assertLessEqual(len(command.encode("ascii")), 240)
            # Reconstruct only. Do not execute the actual guest disk probe.
            for command, label, _ in checks[:-1]:
                result = subprocess.run(["sh", "-c", command.replace(
                    "/tmp/uefi12345678-probe", tmp + "/probe")],
                    text=True, capture_output=True, check=True)
                self.assertIn(label, result.stdout)
            self.assertEqual(Path(tmp, "probe").read_text(), probe)

    def test_guest_mount_proof(self):
        prefix = guest_probe("uefi12345678").split('for m in / /usr /home;',1)[0]
        mocks = '''sysenv() { [ "$RAM" = present ] && echo 0; [ "$RAM" = present ]; }
        mount() { [ "$FAIL" = mount ] && return 1; printf '%s\\n' "$TABLE"; }
        test() { if [ "$1" = -b ]; then [ "$FAIL" != block ]; else command test "$@"; fi; }\n'''
        good = ('/dev/nvme0p0 on / type mfs (rw)\n/dev/nvme0p1 on /usr type mfs (rw)\n'
                '/dev/nvme0p2 on /home type mfs (rw)')
        cases = [(good, '', '', True), (good, 'present', '', False),
                 (good+'\nnone on / type tmpfs (rw)', '', '', False),
                 (good.replace('nvme0p2','nvme1p2'), '', '', False),
                 (good, '', 'mount', False), (good, '', 'block', False)]
        for table, ram, fail, expect in cases:
            with self.subTest(table=table, ram=ram, fail=fail):
                result = subprocess.run(['sh','-c',mocks+prefix],
                                        env={**os.environ,'TABLE':table,'RAM':ram,'FAIL':fail},
                                        capture_output=True,text=True,timeout=5)
                self.assertEqual(result.returncode == 0, expect, result.stderr)

    def test_artifact_checksum_and_report_fail_closed(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)
            data = b"disposable fixture image"
            expected = hashlib.sha256(data).hexdigest()
            compressed = path / (IMAGE + ".gz")
            compressed.write_bytes(gzip.compress(data))
            manifest = path / "SHA256SUMS.raw"
            line = f"{expected}  {IMAGE}\n"
            manifest.write_text(line)
            self.assertEqual(extract_image(path, path / "raw"), expected)
            self.assertEqual((path / "raw").read_bytes(), data)
            manifest.write_text(line + line)
            with self.assertRaises(ValueError):
                extract_image(path, path / "duplicate")
            manifest.write_text(line)
            compressed.write_bytes(gzip.compress(b"changed"))
            with self.assertRaises(ValueError):
                extract_image(path, path / "tampered")
            report = path / "status.json"
            report.write_text(json.dumps({"login": True, "medium": "native NVMe HDD"}))
            with self.assertRaises(ValueError):
                validate_report(report)
            report.write_text(json.dumps({"login": True, "medium": "native NVMe HDD",
                                          "nvme_io_delta": {"rd_bytes": 512, "wr_bytes": 512}}))
            self.assertEqual(validate_report(report)["nvme_io_delta"]["wr_bytes"], 512)


if __name__ == "__main__":
    unittest.main()
