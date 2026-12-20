"""Host tests for the installed MINIX runtime matrix. No QEMU required."""
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import qa_minix_runtime as qa


class RuntimeTests(unittest.TestCase):
    def run_matrix(self, *flags, fail=None):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            files = [root / name for name in ("sata", "hdd", "code", "vars")]
            for path in files:
                path.write_bytes(b"fixture")
            out = root / "logs"
            calls = {}

            def guest(cmd, **kwargs):
                nvram = Path(cmd[-2])
                self.assertEqual(nvram.read_bytes(), b"fixture")
                nvram.write_bytes(b"changed")
                name = nvram.parent.name
                self.assertNotIn(name, calls)
                self.assertEqual(Path(cmd[-4]), files[0])
                self.assertEqual(kwargs["env"]["MINIX_REQUIRE_UEFI_ACPI"], "1")
                self.assertEqual(kwargs["env"]["MINIX_REQUIRE_RTC"], "1")
                calls[name] = cmd[2:-4]
                return qa.subprocess.CompletedProcess(cmd, int(name == fail))

            with patch("builtins.print"), patch.object(qa.sys, "argv", ["qa", *map(str, files), str(out), *flags]), \
                    patch.object(qa.subprocess, "run", side_effect=guest):
                rc = qa.main()
            self.assertEqual(files[-1].read_bytes(), b"fixture")
            results = json.loads((out / "summary.json").read_text())
            self.assertEqual([r["case"] for r in results], list(calls))
            self.assertEqual([r["case"] for r in results if r["exit"]],
                             [fail] if fail else [])
            return rc, calls

    def test_extended_continues_after_failure(self):
        rc, calls = self.run_matrix("--additional-only", "--smp", fail="acpi-poweroff")
        self.assertEqual(rc, 1)
        self.assertEqual(set(calls), {"static-compile", "cxx-compile", "parallel-vm",
                                     "service-refresh", "acpi-poweroff",
                                     "smp-2", "smp-4", "smp-8", "vm-smp-4"})
        self.assertIn("--poweroff", calls["acpi-poweroff"])
        for n in ("2", "4", "8"):
            self.assertEqual(calls["smp-" + n][-3:], ["--storage-only", "--cpus", n])
        self.assertEqual(calls["vm-smp-4"][-4:],
                         ["--runtime-check", "vm-smp", "--cpus", "4"])

    def test_default_covers_vm_regressions(self):
        rc, calls = self.run_matrix()
        self.assertEqual(rc, 0)
        for probe in ("vm-prefix", "vm-range", "vm-unmap-ownership"):
            self.assertEqual(calls[probe][-2:], ["--runtime-check", probe])
        self.assertNotIn("smp-2", calls)


if __name__ == "__main__":
    unittest.main()
