#include <minix/type.h>
#include <minix/const.h>
#include <minix/syslib.h>
#include <minix/sysutil.h>
#include <stdlib.h>
#include "vm.h"
#include "proto.h"
#include "pt64_vm_reservation.h"

#define CHECK(e) do { if (!(e)) return __LINE__; } while (0)
#define N 8u
static struct pt64_vm_reservation reservation;
static _Alignas(4096) uint64_t alias_words[N][VM_PT64_ENTRIES];
static unsigned char used[N];
static unsigned maps, unmaps, mapped, fail_map, fail_unmap, bad_alias;
static phys_bytes mapped_phys;
int total_pages;
static uint64_t *mapped_alias;
int cache_freepages(int pages) { (void)pages; return 0; }
int sys_memset(endpoint_t who, unsigned long pattern, phys_bytes base,
    phys_bytes bytes)
{
    (void)who; (void)pattern; (void)base; (void)bytes;
    abort(); /* allocator must not use a kernel-assisted clear in this path */
}
void panic(const char *fmt, ...) { (void)fmt; abort(); }
void __assert13(const char *file, int line, const char *func, const char *expr);
void __assert13(const char *file, int line, const char *func, const char *expr)
{ (void)file; (void)line; (void)func; (void)expr; abort(); }

static int
map(void *arg, phys_bytes phys, size_t pages, uint64_t **alias)
{
    (void)arg;
    ++maps;
    if (fail_map) return ENOMEM;
    if (mapped || pages != N) return EINVAL;
    mapped = 1;
    mapped_phys = phys;
    mapped_alias = alias_words[0] + bad_alias;
    *alias = mapped_alias;
    return OK;
}
static int
unmap(void *arg, uint64_t *alias, size_t pages)
{
    (void)arg;
    ++unmaps;
    if (!mapped || alias != mapped_alias || pages != N) return EINVAL;
    if (fail_unmap) return EIO;
    mapped = 0;
    return OK;
}

static int
free_count(void)
{
    int nodes, pages, largest;
    memstats(&nodes, &pages, &largest);
    return pages;
}

int main(void);
int
main(void)
{
    struct memory memory[NR_MEMS] = {{0}};
    memory[0].base = 128;
    memory[0].size = 2*N;
    mem_init(memory);
    const struct pt64_vm_reservation_ops ops = {map, unmap};
#define CREATE(n) pt64_vm_reservation_create(&reservation, (n), 48, used, N, &ops, NULL)
    CHECK(free_count() == 2*N);
    CHECK(CREATE(0) == EINVAL && CREATE(N+1) == EINVAL && !maps);
    fail_map = 1;
    CHECK(CREATE(N) == ENOMEM && maps == 1 && !mapped &&
        !reservation.pages && free_count() == 2*N);
    fail_map = 0;
    bad_alias = 1;
    CHECK(CREATE(N) == EINVAL && !mapped && free_count() == 2*N && unmaps == 1);
    /* Failed rollback cannot return the still-mapped run to the physical
     * allocator. Retry unmap later, then release exactly the same run. */
    fail_unmap = 1;
    int rc = CREATE(N);
    CHECK(rc == EIO && mapped && reservation.pages == N &&
        reservation.arena.pt.state == PT64_VM_EMPTY && free_count() == N);
    CHECK(alloc_mem(N+1, PAF_CONTIG) == NO_MEM);
    CHECK(pt64_vm_reservation_release(&reservation) == EIO && free_count() == N);
    fail_unmap = 0;
    CHECK(pt64_vm_reservation_release(&reservation) == OK &&
        !mapped && !reservation.pages && free_count() == 2*N);
    bad_alias = 0;
    CHECK(CREATE(N) == OK && free_count() == N && mapped &&
        reservation.arena.pt.pt_tree.root.phys == mapped_phys);
    /* Actual alloc_mem cannot hand these reserved frames to another user. */
    phys_clicks other[N];
    for (size_t i = 0; i < N; ++i) {
        other[i] = alloc_mem(1, PAF_CONTIG);
        CHECK(other[i] != NO_MEM && (CLICK2ABS(other[i])+VM_PAGE_SIZE <= mapped_phys ||
            CLICK2ABS(other[i]) >= mapped_phys+N*VM_PAGE_SIZE));
    }
    CHECK(!free_count());
    CHECK(alloc_mem(1, PAF_CONTIG) == NO_MEM);
    for (size_t i = 0; i < N; ++i) free_mem(other[i], 1);
    struct vm_pt64_mapping old;
    CHECK(vm_pt64_map(&reservation.arena.pt.pt_tree, UINT64_C(0x200000),
        UINT64_C(0x200000000), VM_PT64_USER) == VM_PT64_OK);
    CHECK(pt64_vm_reservation_release(&reservation) == EBUSY && free_count() == N && mapped);
    CHECK(vm_pt64_unmap(&reservation.arena.pt.pt_tree, UINT64_C(0x200000),
        &old) == VM_PT64_OK);
    fail_unmap = 1;
    CHECK(pt64_vm_reservation_release(&reservation) == EIO && free_count() == N &&
        reservation.arena.pt.state == PT64_VM_EMPTY && mapped);
    fail_unmap = 0;
    CHECK(pt64_vm_reservation_release(&reservation) == OK && free_count() == 2*N);
    CHECK(CREATE(N) == OK && pt64_vm_seal(&reservation.arena.pt) == OK);
    CHECK(pt64_vm_reservation_release(&reservation) == EBUSY && free_count() == N && mapped);
    return 0;
}
