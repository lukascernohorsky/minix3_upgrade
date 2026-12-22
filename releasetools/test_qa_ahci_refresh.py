#!/usr/bin/env python3
"""Host regressions for M12c: no QEMU or real block devices."""
import ast
import hashlib
import os
from pathlib import Path
import shlex
import subprocess
import tempfile
import unittest

from qa_ahci_refresh import (DISK_BYTES, DISK_SECTORS, SECTOR, create_scratch,
                            guest_script, sector, tags, validate_inputs, validate_qemu_path,
                            verify_scratch)

NONCE = "uefi1234abcd"


class AHCIRefreshTest(unittest.TestCase):
    def test_scratch_is_private_exclusive_and_whole_disk_checked(self):
        with tempfile.TemporaryDirectory() as work:
            scratch = create_scratch(work, NONCE)
            self.assertEqual(scratch.stat().st_size, DISK_BYTES)
            self.assertEqual(scratch.read_bytes()[:SECTOR], sector(tags(NONCE)[0]))
            with self.assertRaises(FileExistsError):
                create_scratch(work, NONCE)
            with self.assertRaises(RuntimeError):
                verify_scratch(scratch, NONCE)
            with scratch.open("r+b") as disk:
                disk.seek(SECTOR)
                disk.write(b"".join(sector(tag) for tag in tags(NONCE)[1:]))
            self.assertEqual(verify_scratch(scratch, NONCE),
                             hashlib.sha256(scratch.read_bytes()).hexdigest())
            with scratch.open("r+b") as disk:
                disk.seek(DISK_BYTES - 1)
                disk.write(b"x")
            with self.assertRaises(RuntimeError):
                verify_scratch(scratch, NONCE)

    def test_inputs_refuse_nonregular_alias_and_symlink(self):
        with tempfile.TemporaryDirectory() as work:
            files = [Path(work) / x for x in ("a", "b", "c")]
            for f in files:
                f.write_bytes(b"fixture")
            validate_inputs(*files)
            empty = Path(work) / "empty"
            empty.touch()
            with self.assertRaises(ValueError):
                validate_inputs(files[0], files[1], empty)
            for path in ("unsafe,path", "unsafe\npath"):
                with self.assertRaises(ValueError):
                    validate_qemu_path(path)
            link = Path(work) / "link"
            link.symlink_to(files[0])
            for bad in (link, Path(work), files[0]):
                with self.assertRaises(ValueError):
                    validate_inputs(files[0], files[1], bad)
            hard = Path(work) / "hard"
            os.link(files[0], hard)
            with self.assertRaises(ValueError):
                validate_inputs(files[0], files[1], hard)

    def run_fixture(self, mode):
        with tempfile.TemporaryDirectory() as work_text:
            work = Path(work_text)
            scratch = create_scratch(work, NONCE)
            initial = scratch.read_bytes()
            mounts = work / "mounts"
            mounts.write_text("bootramdisk on / type mfs (rw)\nnone on /proc type procfs (rw)\n")
            if mode == "wrong-root":
                mounts.write_text("/dev/c0d0p0 on / type mfs (rw)\n")
            elif mode == "mounted":
                with mounts.open("a") as out:
                    out.write("/dev/c0d0p1 on /mnt type mfs (rw)\n")
            if mode == "wrong-anchor":
                with scratch.open("r+b") as disk:
                    disk.write(b"NO")
                initial = scratch.read_bytes()
            service = work / "minix-service"
            service.write_text('''#!/bin/sh
printf '%s\\n' "$*" >> "$FIXTURE/calls"
[ "$*" = "refresh ahci_0" ] || exit 99
if [ "$MODE" = failed-refresh ]; then exit 1; fi
if [ "$MODE" = data-loss ]; then
    printf BAD | dd of="$FIXTURE/ahci-scratch.img" bs=1 seek=512 conv=notrunc
fi
''')
            service.chmod(0o755)
            prefix = '''sysenv() {
    case "$1" in
      bootramdisk) [ "$MODE" != wrong-flag ] && echo 1 || echo 0;;
      ahci) echo yes;;
      *) return 1;;
    esac
}
devsize() { [ "$MODE" != wrong-size ] && echo 32768 || echo 1; }
test() {
    if [ "$1" = -b ]; then [ "$2" = "$FIXTURE/ahci-scratch.img" ];
    else command test "$@"; fi
}
sync() { :; }
'''
            script = guest_script(NONCE)
            script = script.replace(f"/tmp/{NONCE}-m12c", str(work / "guest-files"))
            script = script.replace("/dev/c0d0", str(scratch))
            script = script.replace("/proc/mounts", str(mounts))
            env = dict(os.environ, FIXTURE=str(work), MODE=mode,
                       PATH=str(work) + ":" + os.environ["PATH"])
            proc = subprocess.run(["sh", "-c", prefix + script], env=env,
                                  capture_output=True, text=True, timeout=15)
            if mode == "ok":
                self.assertEqual(proc.returncode, 0, proc.stderr)
                self.assertIn("M12C_RS_REFRESH_COMPLETED", proc.stdout)
                self.assertIn("M12C_AHCI_DATA_VERIFIED", proc.stdout)
                self.assertEqual((work / "calls").read_text(), "refresh ahci_0\n")
                verify_scratch(scratch, NONCE)
            elif mode in ("failed-refresh", "data-loss"):
                self.assertNotEqual(proc.returncode, 0)
                self.assertNotIn("M12C_AHCI_DATA_VERIFIED", proc.stdout)
                self.assertEqual((work / "calls").read_text(), "refresh ahci_0\n")
                self.assertEqual(scratch.read_bytes()[2 * SECTOR:3 * SECTOR], b"\0" * SECTOR)
            else:
                self.assertNotEqual(proc.returncode, 0)
                self.assertFalse((work / "calls").exists())
                self.assertEqual(scratch.read_bytes(), initial)

    def test_guest_checks_fail_closed(self):
        for mode in ("ok", "wrong-root", "mounted", "wrong-flag", "wrong-size",
                     "wrong-anchor", "failed-refresh", "data-loss"):
            with self.subTest(mode=mode):
                self.run_fixture(mode)

    def test_console_framing(self):
        # Exercise the actual production framing logic, not a second copy.
        harness = Path(__file__).with_name("test_minix_uefi.py")
        tree = ast.parse(harness.read_text())
        nodes = [n for n in tree.body if
                 isinstance(n, ast.Assign) and any(isinstance(t, ast.Name) and
                    t.id == "CONSOLE_COMMAND_MAX" for t in n.targets)
                 or isinstance(n, ast.FunctionDef) and n.name == "runtime_probe_checks"]
        namespace = {"shlex": shlex}
        exec(compile(ast.Module(body=nodes, type_ignores=[]), str(harness), "exec"), namespace)
        script = guest_script(NONCE)
        self.assertNotIn("\n", script)
        checks = namespace["runtime_probe_checks"](script, NONCE, None)
        self.assertGreater(len(checks), 2)
        for command, marker, output in checks:
            self.assertLessEqual(len(command.encode("ascii")), 240)
            self.assertNotIn("\n", command)
            subprocess.run(["sh", "-n", "-c", command], check=True)
        with tempfile.TemporaryDirectory() as work:
            reassembled = Path(work) / "probe"
            for command, marker, output in checks[:-1]:
                result = subprocess.run(
                    ["sh", "-c", command.replace(f"/tmp/{NONCE}-probe", shlex.quote(str(reassembled)))],
                    capture_output=True, text=True, check=True)
                self.assertIn(marker, result.stdout)
            self.assertEqual(reassembled.read_text(), script)

    def test_no_other_disk_transport_accepted(self):
        harness = Path(__file__).with_name("test_minix_uefi.py")
        for options in (["--usb-root"], ["--nvme-root"], ["--disk-slot", "1"],
                        ["--installed"], ["--install-to", "/dev/sda"]):
            result = subprocess.run([os.environ.get("PYTHON", "python3"), str(harness),
                                     "--ahci-recovery", *options,
                                     "dummy", "dummy", "dummy", "dummy"],
                                    capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("error:", result.stderr)


if __name__ == "__main__":
    unittest.main()
