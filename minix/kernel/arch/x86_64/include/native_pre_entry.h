#ifndef MINIX_AMD64_NATIVE_PRE_ENTRY_H
#define MINIX_AMD64_NATIVE_PRE_ENTRY_H
#include "native_handoff.h"
#include "native_boot_vm.h"
#include <minix/param.h>
/* Provided by the trusted loader in a permanent supervisor RW/NX mapping.
 * All fields remain live through kmain and initial VM construction. */
struct amd64_native_pre_entry_state {
    kinfo_t info;
    struct kmessages messages;
    struct amd64_boot_vm vm;
    struct amd64_boot_vm_workspace workspace;
    struct amd64_kernel_root_span supervisor[AMD64_ROOT_MAX_SPANS];
};
_Static_assert(sizeof(struct amd64_native_pre_entry_state)<=AMD64_NATIVE_STATE_WINDOW,"loader permanent state window");
kinfo_t *amd64_kernel_pre_entry(const struct amd64_native_handoff *,
    struct amd64_native_pre_entry_state *, uint64_t, uint64_t);
#endif
