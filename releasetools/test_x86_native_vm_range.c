#include "pt64_vm_range.h"
#include <stdint.h>

#define CHECK(e) do { if (!(e)) return __LINE__; } while (0)
#define N 12u
#define BASE UINT64_C(0x100000000)
static _Alignas(4096) uint64_t tables[N][VM_PT64_ENTRIES];
static unsigned used[N], active;
static struct vm_pt64_undo undo[8];
static struct vm_pt64_page allocated[6];
static const struct vm_pt64_workspace workspace = {undo, 8, allocated, 6};

static uint64_t *
resolve_table(void *opaque, uint64_t phys)
{
    (void)opaque;
    if (phys < BASE || (phys - BASE) % VM_PT64_PAGE_SIZE ||
        (phys - BASE) / VM_PT64_PAGE_SIZE >= N)
        return NULL;
    unsigned i = (unsigned)((phys - BASE) / VM_PT64_PAGE_SIZE);
    return used[i] ? tables[i] : NULL;
}
static int
allocate_table(void *opaque, struct vm_pt64_page *page)
{
    (void)opaque;
    for (unsigned i = 1; i < N; ++i) {
        if (used[i]) continue;
        used[i] = 1;
        active++;
        page->phys = BASE + (uint64_t)i * VM_PT64_PAGE_SIZE;
        page->words = tables[i];
        return 0;
    }
    return -1;
}
static void
release_table(void *opaque, const struct vm_pt64_page *page)
{
    (void)opaque;
    unsigned i = (unsigned)((page->phys - BASE) / VM_PT64_PAGE_SIZE);
    if (i > 0 && i < N && used[i] && tables[i] == page->words) {
        used[i] = 0;
        active--;
    }
}
int main(void);
int
main(void)
{
    static pt_t pt;
    const uint64_t va = UINT64_C(0x1ff000), phys = BASE + UINT64_C(0x100000);
    const size_t bytes = 2 * VM_PAGE_SIZE;
    const struct vm_pt64_ops ops = {allocate_table, resolve_table, release_table};
    struct vm_pt64_page root = {BASE, tables[0]};
    struct vm_pt64_mapping actual;
    used[0] = 1; active = 1;
    CHECK(pt64_vm_write(&pt, va, phys, bytes, PTF_PRESENT, 0, &workspace) == EBUSY);
    tables[0][0] = 1;
    CHECK(pt64_vm_prepare(&pt, root, 48, &ops, NULL) == EINVAL);
    CHECK(pt.state == PT64_VM_EMPTY);
    tables[0][0] = 0;
    CHECK(pt64_vm_prepare(&pt, root, 48, &ops, NULL) == OK);
    CHECK(pt64_vm_prepare(&pt, root, 48, &ops, NULL) == EINVAL);
    CHECK(pt64_vm_write(&pt, va, phys, bytes, PTF_PRESENT | PTF_WRITE | PTF_EXEC,
        0, &workspace) == EINVAL);
    CHECK(active == 1);
    CHECK(pt64_vm_reserve_tables(&pt,va,va+bytes,1,&workspace)==EFAULT);
    CHECK(pt64_vm_reserve_tables(&pt,va,va+bytes,0,&workspace)==OK);
    CHECK(pt64_vm_reserve_tables(&pt,va,va+bytes,1,&workspace)==OK);
    CHECK(active==5 && pt64_vm_check(&pt,va,bytes,0)==EFAULT);
    CHECK(pt64_vm_write(&pt, va, phys, bytes, PTF_PRESENT | PTF_USER | PTF_WRITE,
        0, &workspace) == OK);
    CHECK(pt64_vm_check(&pt, va, bytes, 1) == OK);
    CHECK(pt64_vm_write(&pt, va, phys, bytes, PTF_PRESENT | PTF_USER,
        WMF_VERIFY, NULL) == EFAULT);
    CHECK(pt64_vm_write(&pt, va, phys, bytes, PTF_PRESENT | PTF_USER,
        WMF_OVERWRITE | WMF_WRITEFLAGSONLY, NULL) == OK);
    CHECK(pt64_vm_check(&pt, va, bytes, 1) == EACCES);
    CHECK(pt64_vm_write(&pt, va, phys, bytes, PTF_PRESENT | PTF_USER | PTF_WRITE,
        WMF_VERIFY, NULL) == OK);
    CHECK(pt64_vm_write(&pt, va, phys, bytes, PTF_PRESENT | PTF_USER | PTF_EXEC,
        WMF_OVERWRITE | WMF_WRITEFLAGSONLY, NULL) == OK);
    CHECK(vm_pt64_lookup(&pt.pt_tree, va + VM_PAGE_SIZE, &actual) == VM_PT64_OK);
    CHECK(actual.phys == phys + VM_PAGE_SIZE &&
        actual.prot == (VM_PT64_USER | VM_PT64_EXEC));
    CHECK(pt64_vm_write(&pt, va, phys, bytes, PTF_PRESENT | PTF_USER,
        WMF_VERIFY, NULL) == EFAULT);
    CHECK(pt64_vm_write(&pt, va, MAP_NONE, bytes, 0,
        WMF_OVERWRITE | WMF_FREE, NULL) == ENOTSUP);
    CHECK(pt64_vm_check(&pt, va, bytes, 0) == OK);
    CHECK(pt64_vm_write(&pt, va, MAP_NONE, bytes, 0, WMF_OVERWRITE, NULL) == OK);
    CHECK(pt64_vm_write(&pt, va, MAP_NONE, bytes, 0, WMF_OVERWRITE, NULL) == OK);
    CHECK(active == 1 && pt64_vm_check(&pt, va, bytes, 0) == EFAULT);
    struct pt64_vm_activation_span spans[4] = {
        {UINT64_C(0xffff800000001000), phys, VM_PAGE_SIZE, PTF_PRESENT|PTF_EXEC},
        {UINT64_C(0xffff800000002000), phys+VM_PAGE_SIZE, VM_PAGE_SIZE, PTF_PRESENT|PTF_WRITE},
        {UINT64_C(0x100000), phys+2*VM_PAGE_SIZE, VM_PAGE_SIZE, PTF_PRESENT|PTF_USER|PTF_EXEC},
        {UINT64_C(0x101000), phys+3*VM_PAGE_SIZE, VM_PAGE_SIZE, PTF_PRESENT|PTF_USER|PTF_WRITE}
    };
    phys_bytes root_phys = 0x1234;
    CHECK(pt64_vm_prepare_activation(&pt, spans, 4, &root_phys) == EFAULT);
    CHECK(root_phys == 0x1234 && pt.state == PT64_VM_INACTIVE);
    for (unsigned i = 0; i < 4; ++i)
        CHECK(pt64_vm_write(&pt, spans[i].va, spans[i].phys, spans[i].bytes,
            spans[i].flags, 0, &workspace) == OK);
    CHECK(pt64_vm_prepare_activation(&pt, spans, 3, &root_phys) == EINVAL);
    CHECK(root_phys == 0x1234 && pt.state == PT64_VM_INACTIVE);
    spans[0].phys += 4*VM_PAGE_SIZE;
    CHECK(pt64_vm_prepare_activation(&pt, spans, 4, &root_phys) == EFAULT);
    spans[0].phys -= 4*VM_PAGE_SIZE;
    spans[3].va = spans[2].va;
    CHECK(pt64_vm_prepare_activation(&pt, spans, 4, &root_phys) == EINVAL);
    spans[3].va += VM_PAGE_SIZE;
    spans[3].phys = spans[2].phys;
    CHECK(pt64_vm_write(&pt, spans[3].va, spans[3].phys, spans[3].bytes,
        spans[3].flags, WMF_OVERWRITE, &workspace) == OK);
    CHECK(pt64_vm_prepare_activation(&pt, spans, 4, &root_phys) == EINVAL);
    spans[3].phys += VM_PAGE_SIZE;
    CHECK(pt64_vm_write(&pt, spans[3].va, spans[3].phys, spans[3].bytes,
        spans[3].flags, WMF_OVERWRITE, &workspace) == OK);
    CHECK(pt64_vm_write(&pt, spans[3].va, spans[3].phys, spans[3].bytes,
        PTF_PRESENT|PTF_USER, WMF_OVERWRITE|WMF_WRITEFLAGSONLY, NULL) == OK);
    CHECK(pt64_vm_prepare_activation(&pt, spans, 4, &root_phys) == EACCES);
    CHECK(root_phys == 0x1234 && pt.state == PT64_VM_INACTIVE);
    CHECK(pt64_vm_write(&pt, spans[3].va, spans[3].phys, spans[3].bytes,
        spans[3].flags, WMF_OVERWRITE|WMF_WRITEFLAGSONLY, NULL) == OK);
    CHECK(pt64_vm_prepare_activation(&pt, spans, 4, &root_phys) == OK);
    CHECK(root_phys == BASE && pt.state == PT64_VM_SEALED);
    CHECK(pt64_vm_prepare_activation(&pt, spans, 4, &root_phys) == EBUSY);
    CHECK(pt64_vm_seal(&pt) == EBUSY);
    CHECK(pt64_vm_write(&pt, va, phys, bytes, PTF_PRESENT, 0, &workspace) == EBUSY);
    CHECK(pt64_vm_check(&pt, va, bytes, 0) == EBUSY);
    CHECK(pt64_vm_reserve_tables(&pt,va,va+bytes,1,&workspace)==EBUSY);
    return 0;
}
