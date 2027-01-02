#!/bin/sh
# Exercise the exact ordinary region-removal and file metadata functions
# with inert local ownership fixtures. No host kernel access or guest execution.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "checked_range.h"
typedef uint64_t vir_bytes;
#define VM_PAGE_SIZE 4096
#define OK 0
#define MAP_NONE 0
#define WMF_OVERWRITE 1
#define SCL_FUNCTIONS 1
#define SCL_DETAIL 2
#define SANITYCHECK(level) ((void)(level))
#define USE(object, expr) do { (void)(object); expr } while (0)
struct phys_region { vir_bytes offset; };
struct vir_region;
struct memtype {
    void (*ev_lowshrink)(struct vir_region *, vir_bytes);
    void (*ev_highshrink)(struct vir_region *, vir_bytes);
};
struct vir_region {
    vir_bytes vaddr, length;
    struct memtype *def_memtype;
    struct phys_region **physblocks;
    struct { struct { int inited; vir_bytes offset; unsigned clearend; } file; } param;
};
struct vmproc { int vm_pt, vm_regions_avl; };
static struct vir_region *active;
static vir_bytes initial_file_offset;
static unsigned initial_clearend;
static int fail_detach, expected_prefix, expected_suffix, detached, dropped, removed, inserted, freed;
static int phys_slot(vir_bytes n) { return (int)(n / VM_PAGE_SIZE); }
static struct phys_region *physblock_get(struct vir_region *r, vir_bytes n)
{ return r->physblocks[phys_slot(n)]; }
static int pt_writemap(struct vmproc *vmp, int *pt, vir_bytes address,
    int mapping, vir_bytes len, int flags, int options)
{
    assert(pt == &vmp->vm_pt && address >= active->vaddr);
    assert(mapping == MAP_NONE && len && !flags && options == WMF_OVERWRITE);
    assert(active->param.file.offset == initial_file_offset && !dropped);
    assert(active->param.file.clearend == initial_clearend);
    if (fail_detach) return ENOMEM;
    ++detached;
    return OK;
}
static void map_subfree(struct vir_region *r, vir_bytes offset, vir_bytes len)
{
    assert(r == active && detached == 1 && !dropped);
    assert(r->param.file.offset == initial_file_offset +
        (expected_prefix ? len : 0));
    assert(r->param.file.clearend == (expected_suffix ? 0 : initial_clearend));
    for (vir_bytes n=offset; n<offset+len; n+=VM_PAGE_SIZE)
        r->physblocks[phys_slot(n)] = NULL;
    ++dropped;
}
static void region_remove(int *tree, vir_bytes address)
{ (void)tree; assert(address == active->vaddr && dropped); ++removed; }
static void region_insert(int *tree, struct vir_region *r)
{ (void)tree; assert(r == active && removed); ++inserted; }
static void map_free(struct vir_region *r)
{ assert(r == active && removed && dropped); ++freed; }
C
# Copy exact production bodies, not rewritten approximations of the code.
awk '/^static void mappedfile_lowshrink\(struct vir_region \*vr, vir_bytes len\)$/ {copy=1}
     copy {print} copy && /^}/ {done=1; exit} END{if (!done) exit 1}' \
    minix/servers/vm/mem_file.c >> "$work/test.c"
awk '/^static void mappedfile_highshrink\(struct vir_region \*vr, vir_bytes len\)$/ {copy=1}
     copy {print} copy && /^}/ {done=1; exit} END{if (!done) exit 1}' \
    minix/servers/vm/mem_file.c >> "$work/test.c"
awk '/^int map_unmap_region\(/ {copy=1} copy {print}
     copy && /^}/ {done=1; exit} END{if (!done) exit 1}' \
    minix/servers/vm/region.c >> "$work/test.c"
cat >> "$work/test.c" <<'C'
int main(void)
{
    const vir_bytes page=VM_PAGE_SIZE;
    struct memtype file={mappedfile_lowshrink,mappedfile_highshrink}, unsupported={0};
    for (unsigned round=0; round<64; round++) {
        struct phys_region p0={0}, p1={page};
        /* Exercise both resident and lazy retained pages. */
        struct phys_region *slots[2]={&p0, round%2 ? &p1 : NULL};
        struct vir_region r={4*page,2*page,&file,slots,{{1,8*page,17}}};
        struct vmproc vmp={0};
        active=&r;initial_file_offset=r.param.file.offset;
        initial_clearend=r.param.file.clearend;expected_suffix=0;
        detached=dropped=removed=inserted=freed=0;
        expected_prefix=1;fail_detach=1;
        assert(map_unmap_region(&vmp,&r,0,page)==ENOMEM);
        assert(r.vaddr==4*page && r.length==2*page);
        assert(r.param.file.offset==initial_file_offset);
        assert(slots[0]==&p0 && slots[1]==(round%2 ? &p1 : NULL));
        assert(!detached && !dropped && !removed && !inserted && !freed);
        fail_detach=0;
        r.def_memtype=&unsupported;
        assert(map_unmap_region(&vmp,&r,0,page)==EINVAL);
        assert(!detached && !dropped && !removed && !inserted && !freed);
        r.def_memtype=&file;
        assert(map_unmap_region(&vmp,&r,0,page)==OK);
        assert(r.vaddr==5*page && r.length==page);
        assert(r.param.file.offset==initial_file_offset+page);
        assert(r.param.file.clearend==17);
        assert(slots[0]==(round%2 ? &p1 : NULL) && slots[1]==NULL);
        if (round%2) assert(p1.offset==0);
        assert(detached==1 && dropped==1 && removed==1 && inserted==1 && !freed);
        initial_file_offset=r.param.file.offset;
        detached=dropped=removed=inserted=freed=0;expected_prefix=0;
        assert(map_unmap_region(&vmp,&r,0,page)==OK);
        assert(detached==1 && dropped==1 && removed==1 && !inserted && freed==1);
        assert(r.param.file.offset==initial_file_offset);
    }
    for (unsigned round=0; round<64; round++) {
        struct phys_region p0={0}, p1={page};
        struct phys_region *slots[2]={round%2 ? &p0 : NULL,&p1};
        struct vir_region r={4*page,2*page,&file,slots,{{1,8*page,17}}};
        struct vmproc vmp={0};
        active=&r;initial_file_offset=r.param.file.offset;
        initial_clearend=r.param.file.clearend;
        detached=dropped=removed=inserted=freed=0;
        expected_prefix=0;expected_suffix=1;fail_detach=1;
        assert(map_unmap_region(&vmp,&r,page,page)==ENOMEM);
        assert(r.vaddr==4*page && r.length==2*page && r.param.file.clearend==17);
        assert(slots[0]==(round%2 ? &p0 : NULL) && slots[1]==&p1);
        assert(!detached && !dropped && !removed && !inserted && !freed);
        fail_detach=0;
        assert(map_unmap_region(&vmp,&r,page,page)==OK);
        assert(r.vaddr==4*page && r.length==page && !r.param.file.clearend);
        assert(r.param.file.offset==initial_file_offset);
        assert(slots[0]==(round%2 ? &p0 : NULL) && !slots[1]);
        assert(detached==1 && dropped==1 && !removed && !inserted && !freed);
        initial_clearend=0;expected_suffix=0;
        detached=dropped=removed=inserted=freed=0;
        assert(map_unmap_region(&vmp,&r,0,page)==OK);
        assert(detached==1 && dropped==1 && removed==1 && freed==1);
    }
    puts("PASS: actual VM suffix unmap preserves original file bytes, clears removed tail only after detach (64 cycles)");
    puts("PASS: actual VM prefix unmap preserves file offset until detach, then commits before dropping references");
    return 0;
}
C
for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
    "${CC:-cc}" -std=c17 -Wall -Wextra -Werror -O2 $flags \
        -I"$root/minix/servers/vm" "$work/test.c" -o "$work/test"
    "$work/test"
done
