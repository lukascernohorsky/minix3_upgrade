"""Check actual ACPICA OS mapping functions with an i386 VM stub."""
from pathlib import Path
import subprocess
import tempfile

src = (Path(__file__).resolve().parents[1] /
       "minix/drivers/power/acpi/osminixxf.c").read_text()
start = src.index("static int\nacpi_page_span(")
stop = src.index("\n}", src.index("AcpiOsUnmapMemory (", start)) + 2
code = r"""
#include <assert.h>
#include <stdio.h>
#include <stdint.h>
#include <sys/mman.h>
#define PAGE_SIZE 4096
#define SELF 42
#define OK 0
typedef uint64_t ACPI_PHYSICAL_ADDRESS;
typedef uint32_t ACPI_SIZE;
static uintptr_t address;
static size_t size;
static int maps, unmaps, fail;
static void *vm_map_phys(int ep, void *addr, size_t length) {
    assert(ep == SELF);
    maps++;
    address = (uintptr_t)addr;
    size = length;
    return fail ? MAP_FAILED : (void *)0x100000;
}
static int vm_unmap_phys(int ep, void *base, size_t length) {
    assert(ep == SELF && (uintptr_t)base == 0x100000 && length == size);
    unmaps++;
    return OK;
}
""" + src[start:stop] + r"""
int main(void) {
    unsigned i;
    for (i = 0; i < PAGE_SIZE; ++i) {
        void *v = AcpiOsMapMemory(0x200000 + i, 36);
        assert(address == 0x200000 && (uintptr_t)v == 0x100000 + i);
        assert(size == (i + 36 > PAGE_SIZE ? 8192 : 4096));
        AcpiOsUnmapMemory(v, 36);
    }
    assert(maps == 4096 && unmaps == maps);
    assert(!AcpiOsMapMemory(0, 0));
    assert(!AcpiOsMapMemory(UINT64_C(0x100000000), 1));
    assert(!AcpiOsMapMemory(UINT32_MAX, 2));
    assert(!AcpiOsMapMemory(1, UINT32_MAX));
    assert(maps == 4096);
    void *last = AcpiOsMapMemory(UINT32_MAX, 1);
    assert(address == 0xfffff000 && size == PAGE_SIZE);
    AcpiOsUnmapMemory(last, 1);
    fail = 1;
    assert(!AcpiOsMapMemory(0x1234, 20));
    AcpiOsUnmapMemory(NULL, 20);
    AcpiOsUnmapMemory(MAP_FAILED, 20);
    assert(unmaps == 4097 && maps == 4098);
    return 0;
}
"""
with tempfile.TemporaryDirectory() as tmp:
    exe = str(Path(tmp) / "map")
    subprocess.run(["cc", "-std=c99", "-Wall", "-Wextra", "-Werror",
                    "-x", "c", "-", "-o", exe], input=code, text=True, check=True)
    subprocess.run([exe], check=True)
print("ACPICA mapping: 4096 offsets, range and failure checks passed")
