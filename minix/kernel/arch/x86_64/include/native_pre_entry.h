#ifndef MINIX_AMD64_NATIVE_PRE_ENTRY_H
#define MINIX_AMD64_NATIVE_PRE_ENTRY_H
#include "boot_memory.h"
#include "native_boot_vm.h"
#include <minix/param.h>

#define AMD64_NATIVE_HANDOFF_MAGIC UINT64_C(0x4d494e4958363448)
#define AMD64_NATIVE_HANDOFF_VERSION 1u
/* Private native loader-to-kernel ABI, not firmware or Multiboot wire data.
 * Loader must have exited firmware services, own every referenced page,
 * construct current four-level tables and preserve this handoff until entry.
 * All arrays are inline; only explicitly owned virtual aliases are pointers. */
struct amd64_native_handoff {
    uint64_t magic;
    uint32_t version, bytes;
    struct amd64_bootstrap_inventory inventory;
    struct amd64_kernel_root current;
    struct amd64_boot_reservation reserved[AMD64_BOOT_MAX_RESERVED];
    struct minix_amd64_boot_module modules[MINIX_AMD64_MAX_MODULES];
    struct amd64_kernel_root_span supervisor[AMD64_ROOT_MAX_SPANS];
    size_t reserved_count, module_count, kernel_index, supervisor_count;
    uint64_t stack_base, stack_bytes, kernel_va, user_sp, user_end;
    uint64_t vm_base;
    unsigned char *vm_alias;
    size_t vm_table_pages, vm_payload_pages;
    const unsigned char *vm_module_alias;
    char params[MINIX_BOOT_PARAM_BUF_SIZE];
};
/* Provided by the trusted loader in a permanent supervisor RW/NX mapping.
 * All fields remain live through kmain and initial VM construction. */
struct amd64_native_pre_entry_state {
    kinfo_t info;
    struct kmessages messages;
    struct amd64_boot_vm vm;
    struct amd64_boot_vm_workspace workspace;
    struct amd64_kernel_root_span supervisor[AMD64_ROOT_MAX_SPANS];
};
kinfo_t *amd64_kernel_pre_entry(const struct amd64_native_handoff *,
    struct amd64_native_pre_entry_state *, uint64_t, uint64_t);
#endif
