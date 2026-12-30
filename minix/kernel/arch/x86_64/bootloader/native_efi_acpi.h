#ifndef MINIX_AMD64_NATIVE_EFI_ACPI_H
#define MINIX_AMD64_NATIVE_EFI_ACPI_H
#include "native_efi_finish.h"

/*
 * Private read-only EFI preflight. Only the firmware's ACPI configuration
 * entry is accepted as the root of discovery. The preserved map must
 * describe each entire read as ACPI reclaim or NVS, with readable
 * attributes. No runtime mapping, grant, table enumeration or AML execution.
 */
#define EFI_ACPI_ROOT_HEADER_BYTES 36u
#define EFI_ACPI_ROOT_MAX_BYTES 65536u
#define EFI_ACPI_RSDP_MAX_BYTES 4096u

static inline uint64_t
efi_acpi_root_pointer(const EFI_SYSTEM_TABLE *st, unsigned *generation)
{
    static const EFI_GUID modern = ACPI_20_TABLE_GUID;
    static const EFI_GUID legacy = ACPI_TABLE_GUID;
    uint64_t ptr[2] = {0, 0};
    unsigned count[2] = {0, 0};
    *generation = 0;
    if (!st || !st->ConfigurationTable || st->NumberOfTableEntries > 1024)
        return 0;
    for (UINTN i = 0; i < st->NumberOfTableEntries; ++i) {
        const EFI_CONFIGURATION_TABLE *e = &st->ConfigurationTable[i];
        const unsigned char *a = (const unsigned char *)&e->VendorGuid;
        const EFI_GUID *guids[] = {&modern, &legacy};
        for (unsigned j = 0; j < 2; ++j) {
            const unsigned char *b = (const unsigned char *)guids[j];
            unsigned k = 0;
            while (k < sizeof(EFI_GUID) && a[k] == b[k]) ++k;
            if (k == sizeof(EFI_GUID)) {
                ++count[j];
                ptr[j] = (uintptr_t)e->VendorTable;
            }
        }
    }
    for (unsigned j = 0; j < 2; ++j) {
        if (!count[j]) continue;
        if (count[j] != 1 || !ptr[j]) return 0;
        *generation = j == 0 ? 2 : 1;
        return ptr[j];
    }
    return 0;
}

static inline int
efi_acpi_bytes_present(const struct amd64_bootstrap_inventory *inv,
    uint64_t base, uint64_t bytes)
{
    unsigned matches = 0;
    if (!base || !bytes || base > UINT64_MAX - bytes ||
        inv->acpi_region_count > AMD64_BOOTSTRAP_MAX_ACPI_REGIONS)
        return 0;
    for (size_t i = 0; i < inv->acpi_region_count; ++i) {
        const struct amd64_bootstrap_acpi_region *r = &inv->acpi_regions[i];
        if ((r->type == AMD64_EFI_ACPI_RECLAIM_MEMORY ||
             r->type == AMD64_EFI_ACPI_MEMORY_NVS) &&
            !(r->attributes & EFI_MEMORY_RP) &&
            base >= r->base && base < r->end && bytes <= r->end - base)
            ++matches;
    }
    return matches == 1;
}

static inline uint64_t
efi_acpi_read_le(const unsigned char *p, unsigned bytes)
{
    uint64_t value = 0;
    for (unsigned i = 0; i < bytes; ++i)
        value |= (uint64_t)p[i] << (8 * i);
    return value;
}

static inline int
efi_acpi_checksums(const unsigned char *p, size_t bytes)
{
    unsigned sum = 0;
    for (size_t i = 0; i < bytes; ++i) sum = (sum + p[i]) & 255u;
    return sum == 0;
}

/* Return only a validation result. The root address is not published. */
static inline int
efi_acpi_root_valid(const struct amd64_bootstrap_inventory *inv,
    uint64_t rsdp, unsigned generation)
{
    const unsigned char *p, *table;
    uint64_t root, length;
    unsigned width = 4;
    if ((generation != 1 && generation != 2) ||
        !efi_acpi_bytes_present(inv, rsdp, 20))
        return 0;
    p = (const unsigned char *)(uintptr_t)rsdp;
    const char sig[] = "RSD PTR ";
    for (size_t i = 0; i < sizeof(sig) - 1; ++i)
        if (p[i] != (unsigned char)sig[i]) return 0;
    if (!efi_acpi_checksums(p, 20)) return 0;
    root = efi_acpi_read_le(p + 16, 4);
    if (generation == 2) {
        if (p[15] < 2 || !efi_acpi_bytes_present(inv, rsdp, 36))
            return 0;
        length = efi_acpi_read_le(p + 20, 4);
        if (length < 36 || length > EFI_ACPI_RSDP_MAX_BYTES ||
            !efi_acpi_bytes_present(inv, rsdp, length) ||
            !efi_acpi_checksums(p, (size_t)length))
            return 0;
        uint64_t xsdt = efi_acpi_read_le(p + 24, 8);
        if (xsdt) { root = xsdt; width = 8; }
    }
    if (!efi_acpi_bytes_present(inv, root, EFI_ACPI_ROOT_HEADER_BYTES))
        return 0;
    table = (const unsigned char *)(uintptr_t)root;
    const char *table_sig = width == 8 ? "XSDT" : "RSDT";
    for (unsigned i = 0; i < 4; ++i)
        if (table[i] != (unsigned char)table_sig[i]) return 0;
    length = efi_acpi_read_le(table + 4, 4);
    if (length < EFI_ACPI_ROOT_HEADER_BYTES ||
        length > EFI_ACPI_ROOT_MAX_BYTES ||
        (length - EFI_ACPI_ROOT_HEADER_BYTES) % width ||
        !efi_acpi_bytes_present(inv, root, length))
        return 0;
    return efi_acpi_checksums(table, (size_t)length);
}
#endif
