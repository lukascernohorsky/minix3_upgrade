#!/usr/bin/env python3
"""Exercise real VM physical-map and whole-region unmap paths with i386 types.

Host probe mocks permissions, VM region lookup and map/unmap operations.
It never requests real physical memory.
"""
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
src = (ROOT / "minix/servers/vm/mmap.c").read_text()
header = (ROOT / "minix/servers/vm/checked_range.h").read_text()
mapping = src[src.index("int do_map_phys("):src.index("int do_remap(")]
unmapping = src[src.index("int do_munmap("):]
shim = """
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
typedef uint32_t vir_bytes, phys_bytes;
typedef int endpoint_t;
#define VM_PAGE_SIZE 4096U
#define VM_MMAPBASE 0x10000U
#define VM_MMAPTOP 0x80000000U
#define OK 0
#define SELF (-1)
#define VM_PROC_NR 2
#define VM_UNMAP_PHYS 3
#define VM_SHM_UNMAP 4
#define SUSPEND (-2)
#define VR_DIRECT 1
#define VR_WRITABLE 2
typedef struct {
    int m_source, m_type;
    struct { endpoint_t ep; phys_bytes phaddr; vir_bytes len; void *reply; }
        m_lsys_vm_map_phys;
    struct { endpoint_t ep; void *vaddr; } m_lsys_vm_unmap_phys;
    struct { endpoint_t forwhom; void *addr; } m_lc_vm_shm_unmap;
    uint32_t VMUM_ADDR, VMUM_LEN;
} message;
struct vir_region { vir_bytes vaddr, length; };
struct vmproc { int vm_regions_avl; };
static struct vmproc vmproc[1];
static struct vir_region region = {0x400000, 8192};
static int mem_type_directphys;
static unsigned permissions, maps, unmaps;
static uint64_t protected_base, protected_bytes;
static int vm_phys_device_overlap(uint64_t base, uint64_t bytes)
{ return protected_bytes && base < protected_base + protected_bytes &&
    protected_base < base + bytes; }
static phys_bytes permission_addr, physical;
static vir_bytes permission_len, mapped_len, unmapped_addr, unmapped_len;
static int vm_isokendpt(endpoint_t ep, int *n)
{ (void)ep; *n = 0; return OK; }
static int map_perm_check(endpoint_t caller, endpoint_t target,
    phys_bytes addr, phys_bytes len)
{ (void)caller; (void)target; ++permissions; permission_addr = addr;
  permission_len = len; return OK; }
static struct vir_region *map_page_region(struct vmproc *vmp,
    vir_bytes min, vir_bytes max, vir_bytes len, int flags, int mapflags,
    void *type)
{ (void)vmp; (void)min; (void)max; (void)flags; (void)mapflags; (void)type;
  ++maps; mapped_len = len; return &region; }
static void phys_setphys(struct vir_region *vr, phys_bytes addr)
{ assert(vr == &region); physical = addr; }
static void panic(const char *fmt, int n) { (void)fmt; (void)n; abort(); }
static int region_search_root(int *p) { (void)p; return 1; }
static int munmap_vm_lin(vir_bytes addr, vir_bytes len)
{ (void)addr; (void)len; abort(); }
static struct vir_region *map_lookup(struct vmproc *vmp, vir_bytes addr,
    void *unused)
{ (void)vmp; (void)unused;
  return addr >= region.vaddr && addr - region.vaddr < region.length ? &region : NULL; }
static int map_unmap_region(struct vmproc *vmp, struct vir_region *vr,
    vir_bytes offset, vir_bytes len)
{ (void)vmp; (void)vr; (void)offset; (void)len; abort(); }
static int map_unmap_range(struct vmproc *vmp, vir_bytes addr, vir_bytes len)
{ (void)vmp; ++unmaps; unmapped_addr = addr; unmapped_len = len; return OK; }
static void sys_diagctl_stacktrace(endpoint_t ep) { (void)ep; }
"""
# Replace pointer-width conversions only in the extracted host translation
# unit, retaining the target's 32-bit physical/virtual arithmetic.
mapping = mapping.replace("(void *) (vr->vaddr + offset)",
                          "(void *)(uintptr_t)(vr->vaddr + offset)")
unmapping = unmapping.replace("(vir_bytes) m->m_lsys_vm_unmap_phys.vaddr",
                              "(vir_bytes)(uintptr_t)m->m_lsys_vm_unmap_phys.vaddr")
unmapping = unmapping.replace("(vir_bytes) m->m_lc_vm_shm_unmap.addr",
                              "(vir_bytes)(uintptr_t)m->m_lc_vm_shm_unmap.addr")
probe = """
int main(void)
{
    message m = {0};
    m.m_source = 10;
    m.m_lsys_vm_map_phys.ep = SELF;
    m.m_lsys_vm_map_phys.phaddr = 0x1fff;
    m.m_lsys_vm_map_phys.len = 2;
    assert(do_map_phys(&m) == OK);
    assert(permission_addr == 0x1fff && permission_len == 2);
    assert(physical == 0x1000 && mapped_len == 8192);
    assert((uintptr_t)m.m_lsys_vm_map_phys.reply == region.vaddr + 4095);

    m.m_lsys_vm_map_phys.phaddr = UINT32_MAX;
    m.m_lsys_vm_map_phys.len = 1;
    assert(do_map_phys(&m) == OK && physical == 0xfffff000U && mapped_len == 4096);
    m.m_lsys_vm_map_phys.len = 2;
    assert(do_map_phys(&m) == EINVAL);
    m.m_lsys_vm_map_phys.phaddr = 1;
    m.m_lsys_vm_map_phys.len = UINT32_MAX;
    assert(do_map_phys(&m) == EINVAL);
    m.m_lsys_vm_map_phys.phaddr = 0;
    assert(do_map_phys(&m) == EINVAL); /* rounded length overflows */
    m.m_lsys_vm_map_phys.len = 0;
    assert(do_map_phys(&m) == EINVAL);
    assert(permissions == 2 && maps == 2);

    /* The ownership check sees the entire rounded mapping, even
     * where the caller's original byte span was permitted. */
    protected_base = 0x2000;
    protected_bytes = 4096;
    m.m_lsys_vm_map_phys.phaddr = 0x1fff;
    m.m_lsys_vm_map_phys.len = 2;
    assert(do_map_phys(&m) == EPERM && permissions == 3 && maps == 2);
    m.m_lsys_vm_map_phys.len = 1;
    assert(do_map_phys(&m) == OK && permissions == 4 && maps == 3);

    m.m_type = VM_UNMAP_PHYS;
    m.m_lsys_vm_unmap_phys.ep = SELF;
    m.m_lsys_vm_unmap_phys.vaddr = (void *)(uintptr_t)(region.vaddr + 4096);
    assert(do_munmap(&m) == EFAULT && unmaps == 0);
    m.m_lsys_vm_unmap_phys.vaddr = (void *)(uintptr_t)region.vaddr;
    assert(do_munmap(&m) == OK && unmaps == 1);
    assert(unmapped_addr == region.vaddr && unmapped_len == region.length);

    m.m_type = VM_SHM_UNMAP;
    m.m_lc_vm_shm_unmap.forwhom = SELF;
    m.m_lc_vm_shm_unmap.addr = (void *)(uintptr_t)(region.vaddr + 4096);
    assert(do_munmap(&m) == EFAULT && unmaps == 1);
    return 0;
}
"""
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / "probe.c"
    path.write_text(shim + header + mapping + "\n" + unmapping + probe)
    subprocess.run(
        [os.environ.get("CC", "cc"), "-std=c99", "-Wall", "-Wextra",
         "-Werror", "-Wno-format", "-fsanitize=undefined",
         "-fno-sanitize-recover=all", str(path),
         "-o", str(Path(tmp) / "probe")], check=True,
    )
    subprocess.run([str(Path(tmp) / "probe")], check=True)
print("VM physical range arithmetic and exact whole-region unmaps OK")
