#ifndef MINIX_VM_AMD64_RANGE_H
#define MINIX_VM_AMD64_RANGE_H
#ifndef _SYSTEM
#define _SYSTEM 1
#endif
#include <sys/errno.h>
#include "pagetable.h"
#include "pt_storage.h"
#include "pt_mapflags.h"

/* Inactive production VM map interface. Zero-init storage before prepare.
 * seal is irreversible here and DOES NOT bind or activate CR3; a future
 * synchronized kernel backend must own the ensuing lifecycle.
 */
int pt64_vm_prepare(pt_t *, struct vm_pt64_page, unsigned,
    const struct vm_pt64_ops *, void *);
int pt64_vm_seal(pt_t *);
int pt64_vm_write(pt_t *, vir_bytes, phys_bytes, size_t, u32_t, u32_t,
    const struct vm_pt64_workspace *);
int pt64_vm_check(const pt_t *, vir_bytes, size_t, int);
#endif
