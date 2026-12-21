#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/kernel/smp.c").read_text()

arch = (root / 'minix/kernel/arch/i386/arch_smp.c').read_text()
start = arch.index('static void ap_finish_booting')
assert 'cpu_set_flag(cpu, CPU_HAS_ENTERED)' in arch[:start]
for step in ('if (!lapic_enable(cpu))', 'fpu_init()', 'app_cpu_init_timer', 'idle_proc'):
    assert arch.index(step,start) < arch.index('ap_boot_finished(cpu)',start)
header = (root / 'minix/kernel/smp.h').read_text()
code = '''
#include <assert.h>
typedef unsigned u32_t;
#define CONFIG_MAX_CPUS 8
#define barrier() __sync_synchronize()
static unsigned ncpus = 8, ap_cpus_booted;
''' + header[header.index('#define CPU_IS_BSP'):header.index('/*\n * Big Kernel Lock')] + \
    'struct cpu cpus[CONFIG_MAX_CPUS];\n' + \
    src[src.index('void ap_boot_finished'):src.index('void smp_ipi_halt_handler')] + '''
int main(void) {
    cpu_set_flag(0, CPU_IS_READY);
    cpu_set_flag(7, CPU_HAS_ENTERED);
    cpu_set_flag(3, CPU_HAS_ENTERED);
    assert(!cpu_is_ready(7));
    ap_boot_finished(7);
    assert(cpu_is_ready(7) && !cpu_test_flag(7, CPU_HAS_ENTERED));
    assert(cpu_is_ready(0) && !cpu_is_ready(3) && ap_cpus_booted==1);
    ap_boot_finished(3);
    assert(cpu_is_ready(3) && ap_cpus_booted==2);
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07h host fixtures passed")
