"""Compile the production startup sequence with a failing firmware stub."""
from pathlib import Path
import os
import subprocess
import tempfile

src = Path(__file__).resolve().parents[1] / "minix/drivers/power/acpi"
acpi = (src / "acpi.c").read_text()
pci = (src / "pci.c").read_text()
steps = ["AcpiInitializeSubsystem", "AcpiInitializeTables", "AcpiLoadTables",
         "AcpiEnableSubsystem", "AcpiInitializeObjects", "AcpiGetDevices"]
code = """
#include <stdio.h>
#include <assert.h>
typedef unsigned ACPI_STATUS;
#define AE_OK 0
#define ACPI_FAILURE(x) ((x) != AE_OK)
static int call, fail, acpi_enabled;
static struct { int apic_enabled, acpi_rsdp; } machine;
static unsigned step(void) { return ++call == fail ? 42 : AE_OK; }
#define sys_getmachine(p) 0
#define init_mem_priv() 0
#define set_machine_mode() ((void)0)
"""
code += "".join("#define " + name + "(...) step()\n" for name in steps)
a = pci.index("ACPI_STATUS pci_scan_devices(void)")
code += pci[a:pci.index("\n}", a)+2] + "\n"
code += acpi[acpi.index("static ACPI_STATUS init_acpica"):acpi.index("static int sef_cb")]
code += """
int main(void) {
    machine.apic_enabled = machine.acpi_rsdp = 1;
    for (fail = 1; fail <= 6; fail++) {
        call = 0; acpi_enabled = 1; init_acpi();
        assert(!acpi_enabled && call == fail);
    }
    call = fail = 0; init_acpi(); assert(acpi_enabled && call == 6);
    machine.apic_enabled = 0; call = 0; init_acpi();
    assert(acpi_enabled && call == 5);
    machine.acpi_rsdp = 0; call = 0; init_acpi();
    assert(!acpi_enabled && !call);
    return 0;
}
"""
with tempfile.TemporaryDirectory() as tmp:
    exe = str(Path(tmp) / "check")
    subprocess.run([os.environ.get("CC", "cc"), "-std=c99", "-Wall", "-Werror",
                    "-x", "c", "-", "-o", exe], input=code, text=True, check=True)
    lines = subprocess.check_output([exe], text=True).splitlines()
    assert lines[:6] == ["ACPI: ACPI failed with err 42 at " + n for n in steps]
    print("ACPICA: six failures, APIC, PIC and missing RSDP passed")
