#!/usr/bin/env python3
"""Exercise actual ACPI OS mapping code with the public MINIX page constant.

Host-side compile and mocked libsys calls. No host PAGE_SIZE is supplied.
VM allocation and access to actual firmware tables are tested by native CI.
"""
import os
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
src = (ROOT / "minix/drivers/power/acpi/osminixxf.c").read_text()
driver = (ROOT / "minix/include/minix/driver.h").read_text()
assert "#include <minix/driver.h>" in src
assert "#include <minix/const.h>" in driver
const = (ROOT / "minix/include/minix/const.h").read_text()
# Extract and compile the actual public, architecture-guarded constant.
start = const.index("/* Memory is allocated in clicks. */")
stop = const.index("/* Click alignment macros. */", start)
clicks = const[start:stop]
assert re.search(r"^#define CLICK_SIZE\s+4096\b", clicks, re.MULTILINE)
start = src.index("static int\nacpi_page_span(")
stop = src.index("/******************************************************************************", src.index("vm_unmap_phys(SELF", start))
code = src[start:stop]
shim = """
#include <assert.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/mman.h>
/* Select the target constant without changing host system headers. */
#ifndef __i386__
#define __i386__ 1
#endif
typedef uint64_t ACPI_PHYSICAL_ADDRESS;
typedef uint32_t ACPI_SIZE;
#define SELF 0
#define OK 0
/* The target uses 32-bit pointers; return a synthetic aligned VM base
 * and record the address/length. Never dereference it on the host. */
static uintptr_t address, virtual_base = 0x200000;
static size_t length;
static unsigned maps, unmaps;
static int fail_map;
static void *vm_map_phys(int who, void *p, size_t n)
{
    assert(who == SELF && n && n % CLICK_SIZE == 0);
    assert((uintptr_t)p % CLICK_SIZE == 0);
    ++maps;
    address = (uintptr_t)p; length = n;
    return fail_map ? MAP_FAILED : (void *)virtual_base;
}
static int vm_unmap_phys(int who, void *p, size_t n)
{
    assert(who == SELF && (uintptr_t)p == virtual_base && n == length);
    ++unmaps;
    return OK;
}
"""
# Constants must precede the mock's references, but host system headers
# must precede the synthetic architecture selection.
split = shim.index("typedef uint64_t")
shim = shim[:split] + clicks + shim[split:]
probe = """
int main(void)
{
    size_t off, span;
    void *p;
    assert(acpi_page_span(0, 1, &off, &span) && off == 0 && span == 4096);
    assert(acpi_page_span(0xfff, 2, &off, &span) && off == 4095 && span == 8192);
    assert(acpi_page_span(0x1000, 4096, &off, &span) && off == 0 && span == 4096);
    assert(acpi_page_span(UINT32_MAX, 1, &off, &span) && off == 4095 && span == 4096);
    assert(!acpi_page_span(UINT32_MAX, 2, &off, &span));
    assert(!acpi_page_span(UINT64_C(0x100000000), 1, &off, &span));
    assert(!acpi_page_span(0, 0, &off, &span));
    assert(!acpi_page_span(0, UINT32_MAX, &off, &span));
    assert(!acpi_page_span(1, UINT64_MAX, &off, &span));

    p = AcpiOsMapMemory(0x12fff, 2);
    assert((uintptr_t)p == virtual_base + 4095);
    assert(address == 0x12000 && length == 8192);
    assert(maps == 1 && unmaps == 0);
    AcpiOsUnmapMemory(p, 2);
    assert(unmaps == 1);
    assert(AcpiOsMapMemory(UINT64_C(0x100000000), 1) == NULL);
    assert(AcpiOsMapMemory(UINT32_MAX, 2) == NULL);
    assert(AcpiOsMapMemory(0x1000, 0) == NULL);
    assert(maps == 1);
    AcpiOsUnmapMemory(NULL, 2);
    AcpiOsUnmapMemory(MAP_FAILED, 2);
    AcpiOsUnmapMemory(p, 0);
    assert(unmaps == 1);

    fail_map = 1;
    assert(AcpiOsMapMemory(0x1000, 1) == NULL && maps == 2);
    return 0;
}
"""
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / "probe.c"
    path.write_text(shim + code + probe)
    subprocess.run(
        [os.environ.get("CC", "cc"), "-std=c99", "-Wall", "-Wextra",
         "-Werror", "-fsanitize=undefined", "-fno-sanitize-recover=all",
         str(path), "-o", str(Path(tmp) / "probe")], check=True,
    )
    subprocess.run([str(Path(tmp) / "probe")], check=True)
print("ACPI map/unmap page spans and i386 limits OK")
