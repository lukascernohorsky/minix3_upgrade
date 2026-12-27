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

/* Boot-process activation preparation: verify every explicitly required
 * live mapping against both expected physical frames and exact effective
 * permissions. The trusted kernel/VM caller supplies the complete set
 * (including supervisor stack, tables and code). On success, seal the
 * inactive tree and publish its owned physical root. No hardware binding,
 * SMP synchronization or ownership transfer occurs here.
 */
#define PT64_VM_ACTIVATION_MAX_SPANS 32u
#define PT64_VM_ACTIVATION_MAX_PAGES 65536u
struct pt64_vm_activation_span {
    vir_bytes va;
    phys_bytes phys;
    size_t bytes;
    u32_t flags;
};
int pt64_vm_prepare_activation(pt_t *, const struct pt64_vm_activation_span *,
    size_t, phys_bytes *);
int pt64_vm_write(pt_t *, vir_bytes, phys_bytes, size_t, u32_t, u32_t,
    const struct vm_pt64_workspace *);
int pt64_vm_check(const pt_t *, vir_bytes, size_t, int);
int pt64_vm_reserve_tables(pt_t *, vir_bytes, vir_bytes, int,
    const struct vm_pt64_workspace *);
#endif
