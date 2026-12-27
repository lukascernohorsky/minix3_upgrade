#ifndef MINIX_VM_AMD64_ARENA_H
#define MINIX_VM_AMD64_ARENA_H
#include "pt64_vm_range.h"

/* A single owned inactive root plus its table-only physical reservation.
 * The caller reserves all pages from the physical allocator and supplies
 * their contiguous, allocator-private RW/NX mapping and disjoint metadata.
 * Neither mapping nor reservation may be released while the arena exists.
 * This alias is outside the prospective target root, not a service payload.
 * Storage starts zeroed; one arena per root; no active CR3 or VMCTL yet. */
struct pt64_vm_arena {
    pt_t pt;
    uint64_t base, end;
    uint64_t *words;
    unsigned char *used;
    size_t pages, count;
};
int pt64_vm_arena_create(struct pt64_vm_arena *, uint64_t, unsigned,
    uint64_t *, size_t, unsigned char *, size_t);
int pt64_vm_arena_destroy_empty(struct pt64_vm_arena *);
#endif
