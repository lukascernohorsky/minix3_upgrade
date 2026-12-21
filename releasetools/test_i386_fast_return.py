#!/usr/bin/env python3
"""Check IF masking in both i386 fast returns, on host or linked MINIX ELF."""
from pathlib import Path
import re
import subprocess
import sys
import tempfile

arch = Path(__file__).resolve().parents[1] / "minix/kernel/arch/i386"


def check(objdump, obj):
    dis = subprocess.check_output(
        [objdump, "-d", "--no-show-raw-insn", str(obj)], text=True)
    for entry, end in (("sysenter", "sysexit"), ("syscall", "sysret")):
        name = "restore_user_context_" + entry
        body = dis.split("<" + name + ">:", 1)[1].split("\n\n", 1)[0]
        ins = [re.sub(r"\s+", "", line.split(":", 1)[1])
               for line in body.splitlines() if ":" in line]
        i = next(i for i, op in enumerate(ins) if op in ("popf", "popfl"))
        # arch_finish_switch_to_user sets IF in the saved PSW. Only mask
        # the scratch register, leaving the saved flags and return values intact.
        assert ins[i-2:i] == ["and$0xfffffdff,%edi", "push%edi"], (name, ins)
        j = ins.index(end)
        assert j > i and ins.count("sti") == int(end == "sysexit"), (name, ins)
        if end == "sysexit":
            assert ins[i+1:j] == ["sti"], ins
        else:
            assert all(op.startswith("mov") for op in ins[i+1:j]), ins
        print(name, "IF stays masked until", end)


if __name__ == "__main__":
    if len(sys.argv) == 3:
        check(*sys.argv[1:])
    else:
        source = (arch / "mpx.S").read_text()
        start = source.index("ENTRY(restore_user_context_sysenter)")
        stop = source.index("ENTRY(restore_user_context_int)", start)
        mask = re.search(r"(?m)^#define\s+IF_MASK\s+\S+",
                         (arch / "include/archconst.h").read_text()).group()
        # Substitute only generated proc offsets and assembler entry macros.
        shim = """
#define ENTRY(sym) .globl sym ; sym:
#define USER_DS_SELECTOR 0x23
#define PCREG 4
#define SPREG 8
#define AXREG 12
#define BXREG 16
#define PSWREG 20
.text
"""
        with tempfile.TemporaryDirectory() as work:
            asm = Path(work) / "return.S"
            obj = asm.with_suffix(".o")
            asm.write_text(mask + "\n" + shim + source[start:stop])
            subprocess.run(["cc", "-m32", "-c", str(asm), "-o", str(obj)], check=True)
            check("objdump", obj)
