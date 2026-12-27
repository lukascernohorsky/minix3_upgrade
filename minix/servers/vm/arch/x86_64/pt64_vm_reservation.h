#ifndef MINIX_VM_AMD64_RESERVATION_H
#define MINIX_VM_AMD64_RESERVATION_H
#include "pt64_vm_arena.h"

/* The active VM backend supplies a private RW/NX alias of the complete
 * physical extent in VM's own address space. map failure leaves no
 * alias; unmap failure leaves the alias intact without releasing any
 * physical frame. Successful unmap retires every CPU translation of
 * the alias before physical pages can be returned to alloc_mem.
 * Neither callback edits the inactive target tree. */
struct pt64_vm_reservation_ops {
    int (*map)(void *, phys_bytes, size_t, uint64_t **);
    int (*unmap)(void *, uint64_t *, size_t);
};
struct pt64_vm_reservation {
    struct pt64_vm_arena arena;
    phys_clicks first;
    size_t pages;
    uint64_t *alias;
    struct pt64_vm_reservation_ops ops;
    void *opaque;
    int mapped;
};
/* Real VM alloc_mem/free_mem owner, after mem_init. Zero-initialized,
 * address-stable storage and external serialization required. A failed
 * create may retain a reservation if alias removal fails: release can
 * retry it. It is never returned to the free bitmap while mapped. */
int pt64_vm_reservation_create(struct pt64_vm_reservation *, size_t, unsigned,
    unsigned char *, size_t, const struct pt64_vm_reservation_ops *, void *);
int pt64_vm_reservation_release(struct pt64_vm_reservation *);
#endif
