#ifndef MINIX_AMD64_NATIVE_LOADER_H
#define MINIX_AMD64_NATIVE_LOADER_H
#include "native_handoff.h"

#define AMD64_KERNEL_LOAD_BASE UINT64_C(0xffffffff80000000)
#define AMD64_KERNEL_LOAD_BYTES UINT64_C(0x10000000)
#define AMD64_KERNEL_LOAD_SEGMENTS 3u
#define AMD64_LOADER_MAX_TABLES 4096u
#define AMD64_NATIVE_STACK_MIN (64u*1024u)
struct amd64_kernel_load_segment {
    uint64_t va, offset, filesz, memsz, mapped_bytes;
    unsigned prot;
};
struct amd64_kernel_load_plan {
    uint64_t entry, bytes;
    struct amd64_kernel_load_segment segment[AMD64_KERNEL_LOAD_SEGMENTS];
};
/* Parse actual linked high-half executable, then copy to owned backing.
 * No relocations, dynamic interpreter, executable BSS, overlapping pages,
 * or writable executable segment. */
int amd64_loader_plan_kernel(const void *, size_t, struct amd64_kernel_load_plan *);
int amd64_loader_copy_kernel(const void *, size_t, unsigned char *, size_t,
    struct amd64_kernel_load_plan *);
struct amd64_loader_input {
    const void *image;
    size_t image_bytes;
    unsigned char *kernel_copy;
    uint64_t kernel_phys;
    size_t kernel_bytes;
    uint64_t *table_copy;
    uint64_t table_phys, table_va;
    size_t table_pages;
    unsigned physical_bits;
    /* Final EFI memory map from successful ExitBootServices, with exact
     * descriptor version 1. No firmware operations after this boundary. */
    const void *efi_map;
    size_t efi_bytes, efi_stride;
    unsigned efi_version;
    uint64_t acpi_rsdp_candidate;
    unsigned acpi_generation;
    struct minix_amd64_boot_module modules[MINIX_AMD64_MAX_MODULES];
    size_t module_count, kernel_index;
    struct amd64_kernel_root_span extra[AMD64_ROOT_MAX_SPANS];
    size_t extra_count;
    uint64_t transition_phys, transition_bytes;
    uint64_t state_va, state_bytes, handoff_va, stack_va, stack_bytes;
    uint64_t vm_alias_va, vm_module_va, user_sp, user_end;
    size_t vm_table_pages, vm_payload_pages;
    char params[MINIX_BOOT_PARAM_BUF_SIZE];
};
/* All copy destinations are firmware-owned writable aliases while the
 * old firmware root is still active; final target aliases are described
 * separately. On failure no handoff is published or root activated. */
int amd64_loader_prepare(const struct amd64_loader_input *,struct amd64_native_handoff *,uint64_t *);
/* Internal common loader entry for firmware adapters. The descriptor
 * layout is the existing typed page inventory layout, not a claim that
 * the firmware was EFI. The caller must establish each loader-owned
 * interval before invoking this function. The EFI entry above also
 * validates its actual firmware descriptor version. */
int amd64_loader_prepare_owned_map(const struct amd64_loader_input *,
    const void *,size_t,size_t,struct amd64_native_handoff *,uint64_t *);
__attribute__((noreturn,visibility("hidden"))) void amd64_native_loader_transfer(uint64_t,uint64_t,uint64_t,uint64_t,uint64_t);
extern const unsigned char amd64_native_loader_transfer_end[] __attribute__((visibility("hidden")));
#endif
