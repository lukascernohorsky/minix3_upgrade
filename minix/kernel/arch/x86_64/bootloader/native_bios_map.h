#ifndef MINIX_AMD64_NATIVE_BIOS_MAP_H
#define MINIX_AMD64_NATIVE_BIOS_MAP_H

#include "native_loader.h"

/* NetBSD's existing BIOS loader uses the original Multiboot memory-map
 * record: 32-bit size (20), two 64-bit quantities and a 32-bit E820 type.
 * Read the wire bytes, not a native LP64 multiboot structure. */
#define AMD64_BIOS_MMAP_RECORD_BYTES 24u
#define AMD64_BIOS_MMAP_MAX_RECORDS 128u
#define AMD64_BIOS_MAX_CLAIMS 64u
#define AMD64_BIOS_MAP_MAX (AMD64_BIOS_MMAP_MAX_RECORDS + 2 * AMD64_BIOS_MAX_CLAIMS)
#define AMD64_BIOS_RAM_BASE UINT64_C(0x100000)

enum amd64_bios_claim_kind {
    AMD64_BIOS_CLAIM_RESERVED = 0,
    AMD64_BIOS_CLAIM_CODE = 1,
    AMD64_BIOS_CLAIM_DATA = 2
};

/* Complete page-aligned ownership intervals, established by the BIOS
 * loader, including the shim, module files, destinations and any still-live
 * bootloader metadata. RESERVED is withheld but grants no loader ownership.
 * The parser itself never reads or writes the claimed physical pages. */
struct amd64_bios_claim {
    uint64_t base, end;
    enum amd64_bios_claim_kind kind;
};

/* Internal typed page descriptors shared with the existing EFI inventory
 * consumer. These are not firmware-generated EFI descriptors. */
struct amd64_bios_map {
    size_t count;
    struct amd64_efi_memory_descriptor descriptors[AMD64_BIOS_MAP_MAX];
};

int amd64_bios_owned_map(const void *,size_t,unsigned,
    const struct amd64_bios_claim *,size_t,struct amd64_bios_map *);

/* Use the real shared native ELF and kernel page-table producer once all
 * BIOS storage has been identified. EFI-specific input fields must be
 * zero; no firmware exit or privileged CPU transition is performed here. */
int amd64_loader_prepare_bios(const struct amd64_loader_input *,
    const void *,size_t,const struct amd64_bios_claim *,size_t,
    struct amd64_native_handoff *,uint64_t *);
#endif
