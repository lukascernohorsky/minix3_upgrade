"""Host tests for the installed MINIX runtime matrix. No QEMU required."""
import ast
import json
import shlex
import subprocess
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
                                     "smp-2", "smp-4", "smp-8", "vm-smp-4",
                                     "smp-poweroff-2"})
        self.assertIn("--poweroff", calls["acpi-poweroff"])
        self.assertEqual(calls["smp-poweroff-2"][-4:],
                         ["--storage-only", "--cpus", "2", "--poweroff"])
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
        self.assertNotIn("smp-poweroff-2", calls)

    def test_runtime_console_framing(self):
        tree = ast.parse(Path(__file__).with_name("test_minix_uefi.py").read_text())
        nodes = [node for node in tree.body if
                 isinstance(node, ast.FunctionDef) and node.name == "runtime_probe_checks"
                 or isinstance(node, ast.Assign) and
                 ast.unparse(node.targets[0]) == "CONSOLE_COMMAND_MAX"]
        scope = {"shlex": shlex}
        exec(compile(ast.Module(body=nodes, type_ignores=[]), "<framing>", "exec"), scope)
        for probe, ok in [("true", True), ("false", False),
                          ("printf '%s' " + shlex.quote("x'\\ " * 120), True),
                          ("false #" + "'" * 400, False)]:
            with self.subTest(probe=probe[:16]), tempfile.TemporaryDirectory() as tmp:
                checks = scope["runtime_probe_checks"](probe, "uefi12345678", None)
                for command, label, _ in checks:
                    self.assertLessEqual(len(command.encode("ascii")), 240)
                    result = subprocess.run(
                        ["sh", "-c", command.replace("/tmp/uefi12345678-probe",
                                                     tmp + "/probe")],
                        capture_output=True, text=True, timeout=5)
                    if label != "uefi12345678-runtime":
                        self.assertEqual(result.returncode, 0)
                        self.assertIn(label, result.stdout)
                if len(checks) > 1:
                    self.assertEqual(Path(tmp, "probe").read_text(), probe)
                self.assertEqual(result.returncode == 0, ok)
                self.assertEqual("uefi12345678-runtime" in result.stdout, ok)

    def test_refresh(self):
        tree = ast.parse(Path(__file__).with_name("test_minix_uefi.py").read_text())
        probe, = [ast.literal_eval(node.value) for node in ast.walk(tree)
                  if isinstance(node, ast.Assign) and
                  ast.unparse(node.targets[0]) == "probes['service-refresh']"]
        script = """
        sleep() { echo retry; }
        dd() {
            if test -e restarted; then
                case "$mode" in
                    error) echo 'I/O error' >&2; return 1;;
                    short) echo '0+1 records out' >&2; return 0;;
                    transient|timeout)
                        if test "$mode" = timeout || test "$tries" -gt 238; then
                            echo 'Resource temporarily unavailable' >&2; return 1
                        fi;;
                esac
            fi
            echo '1+0 records out' >&2
        }
        """
        for mode, ok, retries in [('ready', True, 0), ('transient', True, 2),
                                  ('timeout', False, 240), ('short', False, 0),
                                  ('error', False, 0), ('refresh', False, 0)]:
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as tmp:
                service = Path(tmp, "minix-service")
                service.write_text('#!/bin/sh\ntest "$*" = "refresh random" && '
                                   'test "$mode" != refresh && touch restarted\n')
                service.chmod(0o755)
                cmd = 'export mode=$1 PATH="$PWD:$PATH"; ' + script + probe
                result = subprocess.run(["sh", "-c", cmd, "probe", mode], cwd=tmp,
                                        capture_output=True, text=True, timeout=5)
                self.assertEqual(result.returncode == 0, ok, result.stderr)
                self.assertEqual(result.stdout.count("retry"), retries)
                self.assertEqual(Path(tmp, "restarted").exists(), mode != "refresh")


if __name__ == "__main__":
    unittest.main()
