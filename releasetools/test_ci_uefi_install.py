#!/usr/bin/env python3
"""Exercise UEFI install test scheduling without a VM or large disk IO."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


RUNNER = Path(__file__).with_name("ci_test_minix_uefi_install.sh")
FAKE_QEMU_TEST = r"""
import os
from pathlib import Path
import sys
args = sys.argv[1:]
case = Path(args[-1]).name
assert Path(args[-2]).read_bytes() == b"pristine"
Path(args[-2]).write_bytes(b"used")
if case in {"uefi-install-second", "uefi-second-with-cd", "uefi-second-ahci"}:
    assert args[args.index("--disk-slot") + 1] == "1"
else:
    assert "--disk-slot" not in args
if case == "uefi-second-with-cd":
    assert args[args.index("--keep-cd") + 1] == "dummy.iso"
else:
    assert "--keep-cd" not in args
if "--install-to" in args:
    disk = Path(args[args.index("--install-to") + 1])
    assert disk.stat().st_size == 4 * 1024**3
    with disk.open("r+b") as f:
        assert f.read(4) == (b"\x00" * 4 if case in
            {"uefi-install", "uefi-install-second", "uefi-reject-confirmation"} else b"minx")
        f.seek(0)
        f.write(b"minx" if case in {"uefi-install", "uefi-install-second"} else b"oops")
else:
    assert Path(args[-4]).open("rb").read(4) == b"minx"
    assert ("--storage-only" in args) == (case in
        {"uefi-installed-ide-boot", "uefi-installed-ahci", "uefi-second-with-cd",
         "uefi-second-ahci", "uefi-moved-first"})
    assert ("--ahci" in args) == ("ahci" in case)
sys.exit(23 if case in os.environ["FAIL_CASES"].split() else 0)
"""


class RunCases(unittest.TestCase):
    def run_cases(self, failures="", mode="all"):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            shutil.copyfile(RUNNER, root / RUNNER.name)
            (root / "test_minix_uefi.py").write_text(FAKE_QEMU_TEST)
            (root / "vars").write_bytes(b"pristine")
            out = root / "logs"
            proc = subprocess.run(
                ["bash", str(root / RUNNER.name), "dummy.iso", "code", str(root / "vars"), str(out), mode],
                env={**os.environ, "TMPDIR": tmp, "FAIL_CASES": failures},
                text=True, capture_output=True, timeout=30)
            lines = (out / "uefi-install-results.tsv").read_text().splitlines()
            self.assertEqual(lines[0], "test\tresult\texit")
            self.assertEqual(proc.stdout.splitlines(), lines)
            self.assertFalse(list(root.glob("minix-uefi-install.*")))
            results = {}
            for line in lines[1:]:
                name, result, rc = line.split("\t")
                if result.startswith("SKIP"):
                    self.assertFalse((out / (name + "-case.log")).exists())
                else:
                    self.assertTrue((out / (name + "-case.log")).is_file())
                results[name] = (result, rc)
            return proc.returncode, results

    def test_all_pass_and_keep_full_coverage(self):
        rc, results = self.run_cases()
        self.assertEqual(rc, 0)
        self.assertEqual(len(results), 12)
        self.assertEqual(set(results.values()), {("PASS", "0")})

    def test_independent_lanes_exactly_cover_original_suite(self):
        rc, original = self.run_cases()
        primary_rc, primary = self.run_cases(mode="primary")
        secondary_rc, secondary = self.run_cases(mode="secondary")
        self.assertEqual((rc, primary_rc, secondary_rc), (0, 0, 0))
        self.assertEqual(len(primary), 8)
        self.assertEqual(len(secondary), 4)
        self.assertFalse(set(primary) & set(secondary))
        self.assertEqual({**primary, **secondary}, original)

    def test_group_failure_is_not_hidden(self):
        rc, results = self.run_cases("uefi-install-second", mode="secondary")
        self.assertEqual(rc, 1)
        self.assertEqual(results["uefi-install-second"], ("FAIL", "23"))
        self.assertEqual(len(results), 4)
        rc, results = self.run_cases("uefi-install", mode="primary")
        self.assertEqual(rc, 1)
        self.assertEqual(results["uefi-install"], ("FAIL", "23"))
        self.assertEqual(len(results), 8)

    def test_ide_and_posix_failures_do_not_hide_ahci(self):
        rc, results = self.run_cases("uefi-installed-ide-boot uefi-installed")
        self.assertEqual(rc, 1)
        self.assertEqual(results["uefi-installed"], ("FAIL", "23"))
        self.assertEqual(results["uefi-installed-ide-boot"], ("FAIL", "23"))
        self.assertEqual(results["uefi-installed-ahci"], ("PASS", "0"))
        self.assertEqual(results["uefi-installed-ahci-posix"], ("PASS", "0"))
        self.assertEqual(results["uefi-reject-mounted"], ("PASS", "0"))

    def test_failed_ahci_does_not_hide_ide_or_guards(self):
        rc, results = self.run_cases("uefi-installed-ahci uefi-reject-partitioned")
        self.assertEqual(rc, 1)
        self.assertEqual(results["uefi-installed-ahci"], ("FAIL", "23"))
        self.assertEqual(results["uefi-installed-ahci-posix"], ("SKIP (AHCI boot failed)", "-"))
        self.assertEqual(results["uefi-installed"], ("PASS", "0"))
        self.assertEqual(results["uefi-reject-mounted"], ("PASS", "0"))

    def test_failed_install_skips_only_cases_needing_installed_disk(self):
        rc, results = self.run_cases("uefi-install")
        self.assertEqual(rc, 1)
        self.assertEqual(results.pop("uefi-reject-confirmation"), ("PASS", "0"))
        self.assertEqual(results.pop("uefi-install"), ("FAIL", "23"))
        for name in ("uefi-install-second", "uefi-second-with-cd", "uefi-second-ahci", "uefi-moved-first"):
            self.assertEqual(results.pop(name), ("PASS", "0"))
        self.assertEqual(set(results.values()), {("SKIP (installation failed)", "-")})

    def test_second_install_failure_skips_only_its_boot_probes(self):
        rc, results = self.run_cases("uefi-install-second")
        self.assertEqual(rc, 1)
        self.assertEqual(results.pop("uefi-install-second"), ("FAIL", "23"))
        for name in ("uefi-second-with-cd", "uefi-second-ahci", "uefi-moved-first"):
            self.assertEqual(results.pop(name), ("SKIP (installation failed)", "-"))
        self.assertEqual(set(results.values()), {("PASS", "0")})

    def test_failed_confirmation_does_not_touch_real_install_target(self):
        rc, results = self.run_cases("uefi-reject-confirmation")
        self.assertEqual(rc, 1)
        self.assertEqual(results.pop("uefi-reject-confirmation"), ("FAIL", "23"))
        self.assertEqual(set(results.values()), {("PASS", "0")})


if __name__ == "__main__":
    unittest.main()
