#!/usr/bin/env python3
"""Build-plan regressions and data-model proof without running a full build."""
import contextlib
import io
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import build_minix_arch as build


ROOT = Path(__file__).resolve().parents[1]


class BuildSelection(unittest.TestCase):
    def plan(self, bits):
        with tempfile.TemporaryDirectory() as tmp:
            p = subprocess.run([sys.executable, str(ROOT / "releasetools/build_minix_arch.py"),
                                "--arch", bits, "--plan", "--build-root", tmp],
                               text=True, capture_output=True, check=False)
            plan = json.loads(p.stdout)
            self.assertEqual(p.returncode, 0 if plan["ready"] else 2)
            self.assertEqual(list(Path(tmp).iterdir()), [])
            return plan

    def test_architecture_and_output_isolation(self):
        p32 = build.make_plan(ROOT, ROOT.parent, "32", "release", 2, True)
        p64 = build.make_plan(ROOT, ROOT.parent, "64", "release", 2, True)
        self.assertTrue(p32["ready"], p32["blockers"])
        self.assertFalse(p64["ready"])
        for key in ("objdir", "destdir", "releasedir", "image_prefix", "toolchain"):
            self.assertNotEqual(p32[key], p64[key])
        self.assertEqual(p32["command"][p32["command"].index("-m")+1], "i386")
        self.assertEqual(p32["command"][p32["command"].index("-a")+1], "i386")
        self.assertEqual(p64["command"][p64["command"].index("-m")+1], "amd64")
        self.assertEqual(p64["command"][p64["command"].index("-a")+1], "x86_64")
        self.assertIn("CONFIG_SMP=yes", p32["command"])
        self.assertIn("minix/kernel/arch/x86_64/Makefile.inc", p64["blockers"])
        self.assertEqual(self.plan("i386")["bits"], 32)
        self.assertEqual(self.plan("x86_64")["bits"], 64)

    def test_64_bit_target_never_invokes_i386_build(self):
        for alias in ("64", "amd64", "x86_64"):
            with patch.object(build.subprocess, "call") as call, \
                 contextlib.redirect_stdout(io.StringIO()), \
                 contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(build.main(["--arch", alias, "--phase", "tools"]), 2)
                call.assert_not_called()

    def test_i386_executes_selected_target_and_propagates_exit(self):
        with patch.object(build.subprocess, "call", return_value=17) as call, \
             contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(build.main(["--arch", "32", "--phase", "tools"]), 17)
            command = call.call_args.args[0]
            self.assertEqual(command[command.index("-m")+1], "i386")
            self.assertEqual(command[-1], "tools")
            self.assertEqual(call.call_args.kwargs["cwd"], ROOT)

    def test_missing_port_dirs_are_reported_but_placeholders_do_not_enable(self):
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp)
            target = build.TARGETS["amd64"]
            before = build.missing_port_components(src, target)
            for item in before:
                if item.startswith(("minix/", "sys/")):
                    (src / item).mkdir(parents=True)
            after = build.missing_port_components(src, target)
            self.assertTrue(after)
            self.assertTrue(all(not item.startswith(("minix/", "sys/")) for item in after))


class IPCDataModel(unittest.TestCase):
    # Extract actual existing C message payloads; do not substitute a
    # hand-written representation of their layout. These examples use
    # only builtin integer aliases, so no target libc or multilib runtime
    # is needed to compile ELF32 and ELF64 objects.
    samples = {
        "mess_u64": 56, "mess_1": 80, "mess_3": 64, "mess_4": 80,
        "mess_7": 72, "mess_9": 80, "mess_10": 72, "mess_vmmcp_reply": 64,
    }

    def test_current_32_bit_payloads_and_lp64_blockers(self):
        header = (ROOT / "minix/include/minix/ipc.h").read_text()
        payloads = dict((name, body) for body, name in re.findall(
            r"typedef struct \{([^{}]*)\}\s+(mess_\w+);", header, re.S))
        constants = (ROOT / "minix/include/minix/ipcconst.h").read_text()
        envelope = "\n".join(line for line in constants.splitlines()
                             if line.startswith("#define MINIX_IPC_"))
        prefix = envelope + "\n" + ("typedef __UINT8_TYPE__ uint8_t; typedef __UINT64_TYPE__ uint64_t;"
                  "typedef __INT64_TYPE__ int64_t; typedef uint64_t u64_t;"
                  "typedef uint8_t u8_t;\n")
        code = prefix + "".join(
            f"typedef struct {{{payloads[name]}}} {name};\n"
            f"char layout_{name}[sizeof({name})];\n" for name in self.samples)
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / "probe.c"
            src.write_text(code)
            for bits, elf_class in ((32, 1), (64, 2)):
                obj = Path(tmp) / f"probe{bits}.o"
                subprocess.run(["cc", f"-m{bits}", "-ffreestanding", "-c",
                                str(src), "-o", str(obj)], check=True)
                self.assertEqual(obj.read_bytes()[:4], b"\x7fELF")
                self.assertEqual(obj.read_bytes()[4], elf_class)
                symbols = subprocess.check_output(
                    ["nm", "-S", "--defined-only", str(obj)], text=True)
                sizes = {parts[3].removeprefix("layout_"): int(parts[1], 16)
                         for line in symbols.splitlines()
                         if len(parts := line.split()) == 4 and
                         parts[3].startswith("layout_")}
                expected = {name: 56 for name in self.samples} if bits == 32 else self.samples
                self.assertEqual(sizes, expected)
                print(f"{bits}-bit actual IPC payload sizes: {sizes}")


if __name__ == "__main__":
    unittest.main()
