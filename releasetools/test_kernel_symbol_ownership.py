#!/usr/bin/env python3
"""Check kernel-owned globals across i386 translation units with -fno-common.

Uses the production declarations, definitions and stack reservation. Unrelated
kernel dependencies are stubbed, so this is a host link regression, not a
complete native kernel build.
"""
import os
from pathlib import Path
import re
import shlex
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
kernel = root / "minix/kernel"
arch = kernel / "arch/i386"
cc = shlex.split(os.environ.get("CC", "cc"))

smp_names = ("ncpus", "ht_per_core", "bsp_cpu_id", "cpus")
apic_names = ("lapic_addr", "lapic_eoi_addr", "ioapic_enabled",
              "bsp_lapic_id", "io_apic", "nioapics", "lapic_addr_vaddr")


def definitions(source, names):
    text = source.read_text()
    result = []
    for name in names:
        matches = re.findall(
            r"(?m)^(?:unsigned|int|u32_t|vir_bytes|struct \w+) +"
            + re.escape(name) + r"(?:\[[^\]\n]+\])?;[ \t]*$", text)
        assert len(matches) == 1, (source, name, matches)
        result.extend(matches)
    return "\n".join(result) + "\n"


table = (kernel / "table.c").read_text()
assert re.search(r"(?m)^#define _TABLE\s*$", table)
glo = (kernel / "glo.h").read_text()
macro = re.search(r"(?ms)^#ifdef _TABLE\n.*?^#endif", glo).group()
proto = (arch / "include/arch_proto.h").read_text()
stack_decl, = re.findall(r"(?m)^.*\bk_stacks_start\s*;\s*$", proto)
mpx = (arch / "mpx.S").read_text()
start = mpx.index("LABEL(k_stacks_start)")
start = mpx.rindex(".balign", 0, start)
end = mpx.index("LABEL(k_stacks_end)", start) + len("LABEL(k_stacks_end)")
stack = mpx[start:end]
smp_defs = definitions(kernel / "smp.c", smp_names)
apic_defs = definitions(arch / "apic.c", apic_names)

with tempfile.TemporaryDirectory() as work:
    tmp = Path(work)
    (tmp / "kernel").mkdir()
    (tmp / "minix").mkdir()
    for path in ("arch_smp.h", "minix/cpufeature.h"):
        (tmp / path).write_text("")
    (tmp / "kernel/kernel.h").write_text(
        "#ifndef MOCK_KERNEL_H\n#define MOCK_KERNEL_H\n"
        "typedef unsigned u32_t, vir_bytes, phys_bytes, atomic_t;\n"
        "struct proc;\n"
        "#define EXTERN extern\n" + macro + "\n#endif\n")

    for name, count, smp, apic in (
            ("up-pic", 1, False, False),
            ("up-apic", 1, False, True),
            ("smp-single", 1, True, True),
            ("smp-eight", 8, True, True)):
        headers = '#include "kernel/kernel.h"\n#include "smp.h"\n'
        if apic:
            headers += '#include "apic.h"\n'
        headers += stack_decl + "\n"
        names = ("k_stacks_start",) + (smp_names if smp else ()) + (
            apic_names if apic else ())
        (tmp / "table.c").write_text("#define _TABLE\n" + headers)
        (tmp / "owners.c").write_text(headers +
            (smp_defs if smp else "") + (apic_defs if apic else ""))
        (tmp / "consumer.c").write_text(headers +
            "void *references[] = {" + ", ".join("&" + n for n in names)
            + "};\n")
        (tmp / "stack.S").write_text(
            "#define LABEL(x) .globl x; x:\n"
            "#define K_STACK_SIZE 4096\n.bss\n" + stack + "\n"
            '.section .note.GNU-stack,"",@progbits\n')
        flags = ["-m32", "-fno-common", "-fno-pie",
                 "-ffreestanding", "-Wall", "-Wextra", "-Werror",
                 "-I", str(tmp), "-I", str(kernel), "-I", str(arch),
                 "-DCONFIG_MAX_CPUS=" + str(count)]
        if smp:
            flags += ["-DCONFIG_SMP"]
        if apic:
            flags += ["-DUSE_APIC"]
        for source in ("table.c", "owners.c", "consumer.c", "stack.S"):
            subprocess.run(cc + flags + ["-c", str(tmp / source),
                           "-o", str(tmp / Path(source).with_suffix(".o"))],
                           check=True)
        out = tmp / "linked.o"
        subprocess.run(["ld", "-m", "elf_i386", "-r", "-o", str(out)] +
                       [str(tmp / (s + ".o")) for s in
                        ("table", "owners", "consumer", "stack")], check=True)

        def nm(path, *args):
            return subprocess.check_output(["nm", "-P", *args, str(path)],
                                           text=True).splitlines()

        assert not nm(out, "-u"), name
        assert not set(names) & {line.split()[0] for line in
                                nm(tmp / "table.o", "--defined-only")}, name
        symbols = {line.split()[0]: line.split()[1:]
                   for line in nm(out, "--defined-only")}
        for sym in names:
            assert symbols[sym][0] == "B", (name, sym, symbols[sym])
        assert (int(symbols["k_stacks_end"][1], 16) -
                int(symbols["k_stacks_start"][1], 16)) == 2 * count * 4096
        print(name + ": symbol ownership and i386 link passed")

print("kernel symbol ownership fixtures passed")
