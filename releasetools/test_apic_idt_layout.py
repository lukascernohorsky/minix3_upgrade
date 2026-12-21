#!/usr/bin/env python3
"""Verify i386 APIC fallback slots at a misaligned input offset."""
from pathlib import Path
import re
import subprocess
import tempfile

arch = Path(__file__).resolve().parents[1] / "minix/kernel/arch/i386"
src = (arch / "apic_asm.S").read_text()
hdr = (arch / "apic_asm.h").read_text()
const = (arch / "include/archconst.h").read_text()
stride = int(re.search(r"#define\s+LAPIC_INTR_DUMMY_HANDLER_SIZE\s+(\d+)", hdr)[1])
count = int(re.search(r"#define\s+IDT_SIZE\s+(\d+)", const)[1])
lines = src.splitlines(keepends=True)
macro_start = next(i for i, line in enumerate(lines)
                   if line.startswith("#define lapic_intr_dummy_handler("))
macro_end = next(i for i, line in enumerate(lines)
                 if line.startswith("apic_hwint(0)"))
start = next(i for i, line in enumerate(lines)
             if line.startswith("LABEL(lapic_intr_dummy_handles_start)"))
end = next(i for i, line in enumerate(lines)
           if line.startswith("LABEL(lapic_intr_dummy_handles_end)"))
table_start = start
if ".balign LAPIC_INTR_DUMMY_HANDLER_SIZE" in lines[start - 1]:
    table_start -= 1
fixture = f"""
#define _C_LABEL(x) x
#define LABEL(x) x:
#define LAPIC_INTR_DUMMY_HANDLER_SIZE {stride}
.text
.space 5
""" + "".join(lines[macro_start:macro_end] + lines[table_start:end + 1])
with tempfile.TemporaryDirectory() as tmp:
    obj = Path(tmp) / "apic.o"
    subprocess.run(["cc", "-m32", "-x", "assembler-with-cpp", "-c",
                    "-o", str(obj), "-"], input=fixture, text=True, check=True)
    symbols = subprocess.check_output(["nm", "--defined-only", str(obj)], text=True)
    addr = {name: int(value, 16)
            for value, _, name in (line.split() for line in symbols.splitlines())}
base = addr["lapic_intr_dummy_handles_start"]
end_addr = addr["lapic_intr_dummy_handles_end"]
for vec in range(count):
    assert addr[f"_lapic_intr_dummy_handler_{vec}"] == base + vec * stride, vec
assert base + (count - 1) * stride < end_addr <= base + count * stride
print(f"APIC fallback table: all {count} slots aligned and in bounds")
