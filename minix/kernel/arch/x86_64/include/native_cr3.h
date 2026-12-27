#ifndef MINIX_AMD64_NATIVE_CR3_H
#define MINIX_AMD64_NATIVE_CR3_H
#include <stdint.h>

/* Initial native uniprocessor, four-level, non-PCID address-space switch.
 * The trusted caller owns both roots and proves the live supervisor mappings
 * are preserved (code, stack, CPU tables, interrupt state). The interval is
 * an allocator-owned physical page-table arena, not a user-supplied pointer.
 * This interface does not acquire ownership, allocate, release or invalidate
 * other CPUs. The caller excludes scheduling and concurrent page-table edits.
 */
struct amd64_native_cr3_request {
    uint64_t previous, next, arena_base, arena_end;
    unsigned physical_bits;
};
struct amd64_native_cr3_state {
    uint64_t cr0, cr3, cr4, efer, flags;
};
enum amd64_native_cr3_status {
    AMD64_NATIVE_CR3_OK = 0,
    AMD64_NATIVE_CR3_INVALID = -1,
    AMD64_NATIVE_CR3_MODE = -2,
    AMD64_NATIVE_CR3_STALE = -3
};
int minix_amd64_cr3_check(const struct amd64_native_cr3_request *,
    const struct amd64_native_cr3_state *);
int minix_amd64_cr3_switch(const struct amd64_native_cr3_request *);
/* Two pinned, disjoint arenas. Each request describes one root
 * (previous == next). Only from must match the hardware CR3. */
int minix_amd64_cr3_cross_check(const struct amd64_native_cr3_request *,
    const struct amd64_native_cr3_request *, const struct amd64_native_cr3_state *);
int minix_amd64_cr3_cross(const struct amd64_native_cr3_request *,
    const struct amd64_native_cr3_request *);
#endif
