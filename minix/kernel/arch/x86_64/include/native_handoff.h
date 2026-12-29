#ifndef MINIX_AMD64_NATIVE_HANDOFF_H
#define MINIX_AMD64_NATIVE_HANDOFF_H
#include "boot_memory.h"
#include "native_vm_root.h"
#include <minix/boot_params.h>

#define AMD64_NATIVE_HANDOFF_MAGIC UINT64_C(0x4d494e4958363448)
#define AMD64_NATIVE_HANDOFF_VERSION 1u
#define AMD64_NATIVE_STATE_WINDOW (4u*1024u*1024u)
/* Reserve a bounded boot-private payload pool. The prior twelve-image
 * IPC120 plan used 3578/3584 pages on the Ubuntu compiler, before the
 * real ps executable was added. 4096 pages (16 MiB) keep finite room for
 * the expanded root and ordinary initialization. Exact image gates remain. */
#define AMD64_NATIVE_BOOT_PAYLOAD_PAGES 4096u
#define AMD64_NATIVE_SERVICE_TABLE_PAGES 32u
#define AMD64_NATIVE_SERVICE_BASE UINT64_C(0xffff920000000000)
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
#endif
