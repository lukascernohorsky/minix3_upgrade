#!/usr/bin/env python3
"""Exercise UEFI install test scheduling without a VM or large disk IO."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


RUNNER = Path(__file__).with_name("ci_test_minix_uefi_install.sh")
PRIMARY = Path(__file__).with_name("ci_test_minix_uefi_primary.sh")
FAKE_QEMU_TEST = r"""
import os
from pathlib import Path
import sys
args = sys.argv[1:]
case = Path(args[-1]).name
assert Path(args[-2]).read_bytes() == b"pristine"
Path(args[-2]).write_bytes(b"used")
if case == "uefi-cd":
    assert args[:2] == ["--cdrom", "dummy.iso"]
    sys.exit(23 if case in os.environ["FAIL_CASES"].split() else 0)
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
    def setup_fixture(self, root):
        shutil.copyfile(RUNNER, root / RUNNER.name)
        shutil.copyfile(PRIMARY, root / PRIMARY.name)
        (root / "test_minix_uefi.py").write_text(FAKE_QEMU_TEST)
        (root / "vars").write_bytes(b"pristine")

    def invoke(self, root, failures="", mode="all", snapshot=None, label=None):
        out = root / ("logs-" + (label or mode))
        command = ["bash", str(root / RUNNER.name), "dummy.iso", "code",
                   str(root / "vars"), str(out), mode]
        if snapshot is not None:
            command.append(str(snapshot))
        proc = subprocess.run(
            command, env={**os.environ, "TMPDIR": str(root), "FAIL_CASES": failures},
            text=True, capture_output=True, timeout=30)
        return proc, out

    def cases(self, root, failures="", mode="all", snapshot=None, label=None):
        proc, out = self.invoke(root, failures, mode, snapshot, label)
        lines = (out / "uefi-install-results.tsv").read_text().splitlines()
        self.assertEqual(lines[0], "test\tresult\texit")
        self.assertEqual(proc.stdout.splitlines(), lines)
        self.assertFalse(list(root.glob("minix-uefi-install.*")))
        results = {}
        for line in lines[1:]:
            name, result, rc = line.split("\t")
            self.assertNotIn(name, results)
            if result.startswith("SKIP"):
                self.assertFalse((out / (name + "-case.log")).exists())
            else:
                self.assertTrue((out / (name + "-case.log")).is_file())
            results[name] = (result, rc)
        return proc.returncode, results

    def run_cases(self, failures="", mode="all"):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.setup_fixture(root)
            return self.cases(root, failures, mode)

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

    def test_split_primary_exact_coverage_and_original_snapshot(self):
        rc, original = self.run_cases(mode="primary")
        self.assertEqual(rc, 0)
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.setup_fixture(root)
            snapshot = root / "target.img"
            rc, prepare = self.cases(root, mode="prepare", snapshot=snapshot)
            self.assertEqual(rc, 0)
            self.assertEqual(set(prepare), {"uefi-reject-confirmation", "uefi-install"})
            self.assertEqual(snapshot.stat().st_size, 4 * 1024**3)
            combined = dict(prepare)
            expected = {
                "ide": {"uefi-installed-ide-boot", "uefi-installed"},
                "ahci": {"uefi-installed-ahci", "uefi-installed-ahci-posix"},
                "guards": {"uefi-reject-partitioned", "uefi-reject-mounted"},
            }
            for mode, names in expected.items():
                rc, result = self.cases(root, mode=mode, snapshot=snapshot)
                self.assertEqual(rc, 0)
                self.assertEqual(set(result), names)
                self.assertFalse(set(combined) & set(result))
                combined.update(result)
                with snapshot.open("rb") as image:
                    self.assertEqual(image.read(4), b"minx")
            self.assertEqual(combined, original)

    def test_prepare_confirmation_failure_preserves_successful_disk(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.setup_fixture(root)
            snapshot = root / "target.img"
            rc, prepare = self.cases(root, "uefi-reject-confirmation", "prepare", snapshot)
            self.assertEqual(rc, 1)
            self.assertEqual(prepare["uefi-reject-confirmation"], ("FAIL", "23"))
            self.assertEqual(prepare["uefi-install"], ("PASS", "0"))
            self.assertTrue(snapshot.is_file())
            rc, followup = self.cases(root, mode="ide", snapshot=snapshot)
            self.assertEqual(rc, 0)
            self.assertEqual(set(followup.values()), {("PASS", "0")})

    def test_failed_install_never_exports_and_consumers_refuse(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.setup_fixture(root)
            snapshot = root / "target.img"
            rc, prepare = self.cases(root, "uefi-install", "prepare", snapshot)
            self.assertEqual(rc, 1)
            self.assertEqual(prepare["uefi-install"], ("FAIL", "23"))
            self.assertFalse(snapshot.exists())
            for mode in ("ide", "ahci", "guards"):
                proc, out = self.invoke(root, mode=mode, snapshot=snapshot)
                self.assertEqual(proc.returncode, 2)
                self.assertFalse(out.exists())

    def test_split_ahci_prerequisite_and_independent_ide_guards(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.setup_fixture(root)
            snapshot = root / "target.img"
            self.assertEqual(self.cases(root, mode="prepare", snapshot=snapshot)[0], 0)
            rc, ahci = self.cases(root, "uefi-installed-ahci", "ahci", snapshot)
            self.assertEqual(rc, 1)
            self.assertEqual(ahci["uefi-installed-ahci"], ("FAIL", "23"))
            self.assertEqual(ahci["uefi-installed-ahci-posix"], ("SKIP (AHCI boot failed)", "-"))
            rc, ide = self.cases(root, "uefi-installed-ide-boot", "ide", snapshot)
            self.assertEqual(rc, 1)
            self.assertEqual(ide["uefi-installed"], ("PASS", "0"))
            rc, guards = self.cases(root, "uefi-reject-partitioned", "guards", snapshot)
            self.assertEqual(rc, 1)
            self.assertEqual(guards["uefi-reject-mounted"], ("PASS", "0"))
            with snapshot.open("rb") as image:
                self.assertEqual(image.read(4), b"minx")

    def test_split_invalid_or_existing_snapshot_refused(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.setup_fixture(root)
            snapshot = root / "target.img"
            snapshot.write_bytes(b"wrong")
            for mode in ("prepare", "ide", "ahci", "guards"):
                proc, out = self.invoke(root, mode=mode, snapshot=snapshot)
                self.assertEqual(proc.returncode, 2)
                self.assertFalse(out.exists())
            self.assertEqual(snapshot.read_bytes(), b"wrong")
            for mode in ("prepare", "ide", "ahci", "guards"):
                proc, out = self.invoke(root, mode=mode)
                self.assertEqual(proc.returncode, 2)
                self.assertFalse(out.exists())

    def test_actual_primary_entrypoint_requires_iso_boot_before_install(self):
        for fail, expected in (("", 0), ("uefi-cd", 1),
                               ("uefi-install", 1), ("uefi-reject-confirmation", 1)):
            with self.subTest(fail=fail), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                self.setup_fixture(root)
                out = root / "logs"
                snapshot = root / "export" / "target.img"
                proc = subprocess.run(
                    ["bash", str(root / PRIMARY.name), "dummy.iso", "code",
                     str(root / "vars"), str(out), str(snapshot)],
                    env={**os.environ, "TMPDIR": tmp, "FAIL_CASES": fail},
                    text=True, capture_output=True, timeout=30)
                self.assertEqual(proc.returncode, expected, proc.stdout + proc.stderr)
                self.assertFalse(list(root.glob("minix-uefi-cd.*")))
                self.assertFalse(list(root.glob("minix-uefi-install.*")))
                self.assertEqual((root / "vars").read_bytes(), b"pristine")
                self.assertTrue((out / "uefi-cd-test.log").is_file())
                if fail == "uefi-cd":
                    self.assertFalse((out / "uefi-install-results.tsv").exists())
                    self.assertFalse(snapshot.parent.exists())
                    self.assertIn("not run because ISO boot failed",
                                  (out / "uefi-install-test.log").read_text())
                else:
                    self.assertTrue((out / "uefi-install-results.tsv").is_file())
                self.assertEqual(snapshot.exists(), fail not in {"uefi-cd", "uefi-install"})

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
