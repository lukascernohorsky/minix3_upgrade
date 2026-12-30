#ifndef MINIX_AMD64_NATIVE_EFI_ACPI_H
#define MINIX_AMD64_NATIVE_EFI_ACPI_H
#include "native_efi_finish.h"

/*
 * Private read-only EFI preflight. Only the firmware's ACPI configuration
 * entry is accepted as the root of discovery. The preserved map must
 * describe each entire read as ACPI reclaim or NVS, with readable
 * attributes. No runtime mapping, grant, AML execution, or traversal of
 * internal table pointers.
 */
#define EFI_ACPI_ROOT_HEADER_BYTES 36u
#define EFI_ACPI_ROOT_MAX_BYTES 65536u
#define EFI_ACPI_RSDP_MAX_BYTES 4096u
#define EFI_ACPI_CHILD_MAX_COUNT 256u
#define EFI_ACPI_CHILD_MAX_BYTES (1024u * 1024u)
#define EFI_ACPI_CATALOG_MAX_BYTES (4u * EFI_ACPI_CHILD_MAX_BYTES)

#define EFI_ACPI_CATALOG_FADT 1u
#define EFI_ACPI_CATALOG_MADT 2u
#define EFI_ACPI_CATALOG_MCFG 4u

/* Stack-local metadata for the verified directory. Never in the handoff. */
struct efi_acpi_directory {
    uint64_t base, length, rsdp_length;
    unsigned width;
};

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

/* Only the verified directory itself may supply child identities. */
static inline int
efi_acpi_root_directory(const struct amd64_bootstrap_inventory *inv,
    uint64_t rsdp, unsigned generation, struct efi_acpi_directory *dir)
{
    const unsigned char *p, *table;
    uint64_t root, length, rsdp_length = 20;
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
        rsdp_length = length;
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
    if (root < rsdp + rsdp_length && rsdp < root + length) return 0;
    if (!efi_acpi_checksums(table, (size_t)length)) return 0;
    *dir = (struct efi_acpi_directory){root, length, rsdp_length, width};
    return 1;
}

static inline int
efi_acpi_root_valid(const struct amd64_bootstrap_inventory *inv,
    uint64_t rsdp, unsigned generation)
{
    struct efi_acpi_directory dir;
    return efi_acpi_root_directory(inv, rsdp, generation, &dir);
}

static inline int
efi_acpi_signature(const unsigned char *p, const char *sig)
{
    for (unsigned i = 0; i < 4; ++i)
        if (p[i] != (unsigned char)sig[i]) return 0;
    return 1;
}

/* Private layout checks on an already verified, complete table.
 * The fixed sizes follow the imported ACPICA ACPI_TABLE_FADT (v1),
 * ACPI_TABLE_MADT, ACPI_SUBTABLE_HEADER and ACPI_TABLE_MCFG layouts.
 * These checks do not follow addresses or grant resource access. */
#define EFI_ACPI_FADT_V1_BYTES 116u
#define EFI_ACPI_MADT_FIXED_BYTES 44u
#define EFI_ACPI_MCFG_FIXED_BYTES 44u
#define EFI_ACPI_MCFG_RECORD_BYTES 16u

static inline int
efi_acpi_resource_table_layout(const unsigned char *p, size_t bytes,
    unsigned kind)
{
    switch (kind) {
    case EFI_ACPI_CATALOG_FADT:
        return bytes >= EFI_ACPI_FADT_V1_BYTES;
    case EFI_ACPI_CATALOG_MADT: {
        if (bytes < EFI_ACPI_MADT_FIXED_BYTES) return 0;
        size_t at = EFI_ACPI_MADT_FIXED_BYTES;
        while (at < bytes) {
            if (bytes - at < 2) return 0;
            size_t record = p[at + 1];
            if (record < 2 || record > bytes - at) return 0;
            at += record;
        }
        return 1;
    }
    case EFI_ACPI_CATALOG_MCFG:
        if (bytes < EFI_ACPI_MCFG_FIXED_BYTES + EFI_ACPI_MCFG_RECORD_BYTES ||
            (bytes - EFI_ACPI_MCFG_FIXED_BYTES) % EFI_ACPI_MCFG_RECORD_BYTES)
            return 0;
        for (size_t at = EFI_ACPI_MCFG_FIXED_BYTES; at < bytes;
            at += EFI_ACPI_MCFG_RECORD_BYTES)
            if (p[at + 10] > p[at + 11]) return 0;
        return 1;
    default:
        return 1;
    }
}

/* Return only verification state and table-kind bits, never addresses.
 * Every child is an entry of the already verified firmware directory.
 * The checked lengths bound both reads and aggregate checksum work. No
 * table's internal pointers are followed or resources activated. */
static inline int
efi_acpi_catalog_valid(const struct amd64_bootstrap_inventory *inv,
    uint64_t rsdp, unsigned generation, int *root_verified,
    unsigned *catalog)
{
    struct efi_acpi_directory dir;
    struct { uint64_t base, end; } spans[EFI_ACPI_CHILD_MAX_COUNT];
    unsigned flags = 0;
    uint64_t total = 0;
    *catalog = 0;
    *root_verified = efi_acpi_root_directory(inv, rsdp, generation, &dir);
    if (!*root_verified) return 0;

    size_t count = (size_t)(dir.length - EFI_ACPI_ROOT_HEADER_BYTES) /
        dir.width;
    if (!count || count > EFI_ACPI_CHILD_MAX_COUNT) return 0;
    const unsigned char *entries = (const unsigned char *)(uintptr_t)
        (dir.base + EFI_ACPI_ROOT_HEADER_BYTES);
    for (size_t i = 0; i < count; ++i) {
        uint64_t base = efi_acpi_read_le(entries + i * dir.width, dir.width);
        if (!efi_acpi_bytes_present(inv, base, EFI_ACPI_ROOT_HEADER_BYTES))
            return 0;
        const unsigned char *child = (const unsigned char *)(uintptr_t)base;
        uint64_t bytes = efi_acpi_read_le(child + 4, 4);
        if (bytes < EFI_ACPI_ROOT_HEADER_BYTES ||
            bytes > EFI_ACPI_CHILD_MAX_BYTES ||
            bytes > EFI_ACPI_CATALOG_MAX_BYTES - total ||
            !efi_acpi_bytes_present(inv, base, bytes))
            return 0;
        uint64_t end = base + bytes;
        if ((base < dir.base + dir.length && dir.base < end) ||
            (base < rsdp + dir.rsdp_length && rsdp < end))
            return 0;
        for (size_t j = 0; j < i; ++j)
            if (base < spans[j].end && spans[j].base < end) return 0;
        if (!efi_acpi_checksums(child, (size_t)bytes)) return 0;
        spans[i].base = base;
        spans[i].end = end;
        total += bytes;

        unsigned bit = 0;
        if (efi_acpi_signature(child, "FACP")) bit = EFI_ACPI_CATALOG_FADT;
        else if (efi_acpi_signature(child, "APIC")) bit = EFI_ACPI_CATALOG_MADT;
        else if (efi_acpi_signature(child, "MCFG")) bit = EFI_ACPI_CATALOG_MCFG;
        if (flags & bit) return 0; /* ambiguous singleton identity */
        if (!efi_acpi_resource_table_layout(child, (size_t)bytes, bit)) return 0;
        flags |= bit;
    }
    if ((flags & (EFI_ACPI_CATALOG_FADT | EFI_ACPI_CATALOG_MADT)) !=
        (EFI_ACPI_CATALOG_FADT | EFI_ACPI_CATALOG_MADT))
        return 0;
    *catalog = flags;
    return 1;
}
#endif
