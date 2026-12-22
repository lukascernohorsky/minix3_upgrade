#!/usr/bin/env python3
"""Host regressions for the native USB-only acceptance probe."""
import ast
from pathlib import Path
import subprocess
import tempfile
import unittest
from minix_native_usb import native_usb_checks

NONCE = "uefi12345678"
GOOD = ("/dev/usb0p0 on / type mfs (rw)\n"
        "/dev/usb0p1 on /usr type mfs (rw)\n"
        "/dev/usb0p2 on /home type mfs (rw)\n")

class NativeUsbTest(unittest.TestCase):
    def setUp(self):
        self.checks = native_usb_checks(NONCE)

    def shell_check(self, index, script, stdin=""):
        _, marker, _ = self.checks[index]
        proc = subprocess.run(["sh", "-c", script], input=stdin, text=True,
                              capture_output=True, timeout=5)
        return proc.returncode, marker in proc.stdout.splitlines()

    def mount_check(self, index, table):
        cmd = self.checks[index][0].replace("/proc/mounts", "/dev/stdin")
        return self.shell_check(index, cmd, table)

    def test_command_lengths(self):
        for command, _, _ in self.checks:
            self.assertLessEqual(len(command.encode("ascii")), 240)

    def test_no_ramroot(self):
        cmd = self.checks[0][0]
        self.assertEqual(self.shell_check(0, "sysenv() { return 1; }; " + cmd), (0, True))
        for value in ("0", "1", "yes", ""):
            rc, marker = self.shell_check(
                0, f"sysenv() {{ printf '%s\\n' '{value}'; return 0; }}; " + cmd)
            self.assertNotEqual(rc, 0)
            self.assertFalse(marker)

    def test_mount_identity(self):
        for index in (1, 2, 3):
            self.assertEqual(self.mount_check(index, GOOD), (0, True))
        for index, bad in (
            (1, GOOD.replace("/dev/usb0p0", "bootramdisk")),
            (1, GOOD.replace("on / type mfs", "on / type tmpfs")),
            (1, GOOD + "/dev/usb1p0 on / type mfs (rw)\n"),
            (2, GOOD.replace("usb0p1", "usb1p1")),
            (2, GOOD.replace("usb0p1", "usb0p2")),
            (2, GOOD.replace("on /usr type mfs", "on /usr type tmpfs")),
            (3, GOOD.replace("/dev/usb0p2", "none")),
            (3, GOOD + "/dev/usb1p2 on /home type mfs (rw)\n"),
            (3, GOOD.splitlines()[0] + "\n"),
        ):
            rc, marker = self.mount_check(index, bad)
            self.assertNotEqual(rc, 0, bad)
            self.assertFalse(marker)

    def test_io_requires_each_filesystem_and_propagates_error(self):
        for index, directory in ((4, ""), (5, "/usr"), (6, "/home")):
            command = self.checks[index][0]
            self.assertTrue(command.startswith(f"d={directory}/{NONCE}-usb;"))
            with tempfile.TemporaryDirectory() as work:
                dest = Path(work) / "probe"
                rewritten = command.replace(f"d={directory}/{NONCE}-usb;", f'd="{dest}";', 1)
                self.assertEqual(self.shell_check(index, "sync() { :; }; " + rewritten), (0, True))
                self.assertFalse(dest.exists())
                rc, marker = self.shell_check(index, "sync() { return 1; }; " + rewritten)
                self.assertNotEqual(rc, 0)
                self.assertFalse(marker)

    def test_storage_only_requires_a_real_root_mode(self):
        from types import SimpleNamespace
        tree = ast.parse(Path(__file__).with_name("test_minix_uefi.py").read_text())
        guard, = [node for node in tree.body if isinstance(node, ast.If)
                  and "args.storage_only" in ast.unparse(node.test)
                  and "--storage-only requires" in ast.unparse(node)]
        code = compile(ast.Module(body=[guard], type_ignores=[]), "<storage-only>", "exec")
        def reject(message):
            raise ValueError(message)
        for installed, usb, nvme in ((True, False, False), (False, True, False),
                                     (False, False, True), (False, False, False)):
            scope = {"args": SimpleNamespace(storage_only=True, installed=installed,
                                             usb_root=usb, nvme_root=nvme),
                     "parser": SimpleNamespace(error=reject)}
            if installed or usb or nvme:
                exec(code, scope)
            else:
                with self.assertRaises(ValueError):
                    exec(code, scope)

    def test_qemu_usb_only_topology(self):
        tree = ast.parse(Path(__file__).with_name("test_minix_uefi.py").read_text())
        nodes = [node for node in ast.walk(tree) if isinstance(node, ast.If)
                 and ast.unparse(node.test) == "args.usb_root"
                 and any(isinstance(s, ast.Assign) and ast.unparse(s.targets[0]) == "medium_args"
                         for s in node.body)]
        self.assertEqual(len(nodes), 1)
        assignment = next(s for s in nodes[0].body if isinstance(s, ast.Assign))
        scope = {"image": "fixture.img"}
        exec(compile(ast.Module(body=[assignment], type_ignores=[]), "<usb-topology>", "exec"), scope)
        self.assertEqual(scope["medium_args"], [
            "-device", "qemu-xhci,id=usb",
            "-drive", "file=fixture.img,format=raw,if=none,id=stick,snapshot=on",
            "-device", "usb-storage,bus=usb.0,drive=stick,bootindex=1",
        ])

if __name__ == "__main__":
    unittest.main()
