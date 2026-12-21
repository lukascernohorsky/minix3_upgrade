#!/bin/sh
# Compile production EFI discovery helpers and kernel ACPI parser with
# synthetic tables mapped at addresses accessible by the i386 kernel.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
mkdir "$tmp/kernel"
cat > "$tmp/kernel/kernel.h" <<'C'
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
typedef uint8_t u8_t;
typedef uint16_t u16_t;
typedef uint32_t u32_t;
typedef uint64_t u64_t;
typedef uint32_t phys_bytes;
static struct { uint32_t vir_kern_start; } kinfo = {0xf0400000};
static struct { uint32_t acpi_rsdp; } machine;
static int vm_running;
static char param[9];
static char *env_get(const char *name) { (void)name; return param; }
static void panic(const char *msg) __attribute__((noreturn));
static void panic(const char *msg) { fprintf(stderr, "%s\n", msg); abort(); }
static unsigned io_count, io_port[4], io_value[4];
static inline unsigned inw(unsigned port) { return port == 0x604 ? 0x3c07 : 0x3c06; }
static void outw(unsigned port, unsigned value) {
    if (io_count >= 4) abort();
    io_port[io_count] = port;
    io_value[io_count++] = value;
}
static int platform_tbl_checksum_ok(void *ptr, unsigned length) {
    unsigned char sum = 0, *p = ptr;
    while (length--) sum += *p++;
    return sum == 0;
}
C
: > "$tmp/arch_proto.h"
cat > "$tmp/test.c" <<'C'
#define _GNU_SOURCE
#include <assert.h>
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include "acpi.c"
typedef uint8_t UINT8;
typedef uintptr_t UINTN;
typedef struct { uint32_t a; uint16_t b, c; uint8_t d[8]; } EFI_GUID;
typedef struct { EFI_GUID VendorGuid; void *VendorTable; } EFI_CONFIGURATION_TABLE;
typedef struct { EFI_CONFIGURATION_TABLE *ConfigurationTable; UINTN NumberOfTableEntries; } EFI_SYSTEM_TABLE;
#define PAGE 4096
#define CompareMem memcmp
#define copy_bytes memcpy
C
# Test the exact production discovery functions, without requiring EFI headers.
sed -n '/^static const EFI_GUID acpi_guids\[\]/,/^\/\* Serialize a validated firmware clock/{ /^\/\* Serialize a validated firmware clock/!p; }' \
    "$root/sys/arch/i386/stand/efiboot/minix_efi.c" >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
static void checksum(void *ptr, size_t n, size_t offset) {
    uint8_t *p = ptr, sum = 0;
    p[offset] = 0;
    for (size_t i = 0; i < n; i++) sum += p[i];
    p[offset] = (uint8_t)(0 - sum);
}
static uint32_t phys(void *p) {
    assert((uintptr_t)p < kinfo.vir_kern_start);
    return (uint32_t)(uintptr_t)p;
}
static void sdt(struct acpi_sdt_header *p, const char *sig, unsigned len) {
    memcpy(p->signature, sig, 4);
    p->length = len;
    checksum(p, len, 9);
}
static void rsdp(struct acpi_rsdp *p, int revision, uint32_t rsdt, uint64_t xsdt) {
    memset(p, 0, sizeof(*p));
    memcpy(p->signature, "RSD PTR ", 8);
    p->revision = revision;
    p->rsdt_addr = rsdt;
    p->length = sizeof(*p);
    p->xsdt_addr = xsdt;
    checksum(p, 20, 8);
    if (revision >= 2) checksum(p, sizeof(*p), 32);
}

int main(void) {
    int flags = MAP_PRIVATE | MAP_ANONYMOUS;
#ifdef MAP_32BIT
    flags |= MAP_32BIT;
#endif
    uint8_t *ram = mmap((void *)0x20000000, 16384, PROT_READ | PROT_WRITE, flags, -1, 0);
    assert(ram != MAP_FAILED && (uintptr_t)ram + 16384 < kinfo.vir_kern_start);
    assert(sizeof(struct acpi_rsdp) == 36 && sizeof(struct acpi_sdt_header) == 36);
    assert(offsetof(struct acpi_fadt_header, flags) == 112);
    assert(offsetof(struct acpi_fadt_header, xdsdt) == 140);
    struct acpi_rsdp *v2 = (void *)ram, *v1 = (void *)(ram+64);
    struct acpi_sdt_header *xsdt = (void *)(ram+256), *rsdtp = (void *)(ram+512);
    struct acpi_madt_hdr *madt = (void *)(ram+1024);
    struct acpi_madt_ioapic *io = (void *)(madt+1);
    struct acpi_fadt_header *fadt = (void *)(ram+2048);
    struct acpi_sdt_header *dsdt = (void *)(ram+3072);
    uint8_t aml[] = {0x08, '_', 'S', '5', '_', 0x12, 0x06, 0x02, 0x0a, 5, 0x0a, 5};
    memcpy(dsdt+1, aml, sizeof(aml));
    sdt(dsdt, "DSDT", sizeof(*dsdt)+sizeof(aml));
    fadt->xdsdt = phys(dsdt);
    fadt->pm1a_cnt_blk = 0x604;
    fadt->pm1_cnt_len = 2;
    sdt(&fadt->hdr, "FACP", sizeof(*fadt));
    io->hdr.type = ACPI_MADT_TYPE_IOAPIC;
    io->hdr.length = sizeof(*io);
    io->address = 0xfec00000;
    sdt(&madt->hdr, "APIC", sizeof(*madt)+sizeof(*io));
    uint64_t xentries[] = {phys(madt), UINT64_C(0x100000000), phys(fadt)};
    memcpy(xsdt+1, xentries, sizeof(xentries));
    sdt(xsdt, "XSDT", sizeof(*xsdt)+sizeof(xentries));
    uint32_t rentries[] = {phys(madt), phys(fadt)};
    memcpy(rsdtp+1, rentries, sizeof(rentries));
    sdt(rsdtp, "RSDT", sizeof(*rsdtp)+sizeof(rentries));
    rsdp(v2, 2, phys(rsdtp), phys(xsdt));
    rsdp(v1, 0, phys(rsdtp), 0);
    EFI_CONFIGURATION_TABLE config[] = {
        {acpi_guids[1], v1}, {acpi_guids[0], v2}
    };
    EFI_SYSTEM_TABLE st = {config, 2};
    UINTN len = 0;
    assert(efi_acpi_rsdp(&st, &len) == v2 && len == 36);
    v2->extended_checksum ^= 1;
    assert(efi_acpi_rsdp(&st, &len) == v1 && len == 20);
    assert(!acpi_read_rsdp(phys(v2)));
    v2->extended_checksum ^= 1;
    config[0].VendorGuid.a ^= 1;
    v2->length = 0xffffffff;
    assert(!rsdp_length(v2) && !acpi_read_rsdp(phys(v2)));
    assert(efi_acpi_rsdp(&st, &len) == NULL && len == 0);
    rsdp(v2, 2, phys(rsdtp), phys(xsdt));
    assert(!acpi_read_rsdp(0) && !acpi_address_ok(UINT64_C(0x100000000), 36));
    assert(acpi_scan_rsdp(phys(ram), phys(ram+128)) == phys(v2));
    char cmd[64] = {0};
    append_acpi_rsdp(cmd, phys(v2));
    assert(!strncmp(cmd, " acpirsdp=", 10) && strlen(cmd) == 18);
    strcpy(param, cmd+10);
    assert(acpi_boot_address(param) == phys(v2));
    assert(!acpi_boot_address("ff") && !acpi_boot_address("fffffffff") &&
           !acpi_boot_address("1234567z") && !acpi_boot_address("00000000"));
    acpi_init();
    assert(machine.acpi_rsdp == phys(v2) && sdt_count == 2);
    assert(acpi_get_table_base("APIC") == phys(madt));
    assert(acpi_get_table_length("APIC") == madt->hdr.length);
    assert(acpi_get_ioapic_next() == io && !acpi_get_ioapic_next());
    assert(pm1a_cnt_blk == 0x604 && slp_typa == 5 << 10);
    acpi_poweroff();
    assert(io_count == 2 && io_port[0] == 0x604 && io_port[1] == 0x604);
    assert(io_value[0] == 0x1403 && io_value[1] == 0x3403);
    io_count = 0;
    pm1b_cnt_blk = 0x608;
    slp_typb = 3 << 10;
    acpi_poweroff();
    assert(io_count == 4);
    assert(io_port[0] == 0x604 && io_port[1] == 0x608 &&
           io_port[2] == 0x604 && io_port[3] == 0x608);
    assert(io_value[0] == 0x1403 && io_value[1] == 0x0c02 &&
           io_value[2] == 0x3403 && io_value[3] == 0x2c02);
    pm1b_cnt_blk = 0;
    acpi_init();
    assert(sdt_count == 2);
    xsdt->checksum ^= 1;
    assert(!acpi_load_root(phys(xsdt), 8));
    rsdp(v2, 2, phys(rsdtp), UINT64_C(0x100000000));
    initialized = 0;
    acpi_init();
    assert(machine.acpi_rsdp == phys(v2) && sdt_count == 2);
    snprintf(param, sizeof(param), "%08x", phys(v1));
    initialized = 0;
    acpi_init();
    assert(machine.acpi_rsdp == phys(v1) && sdt_count == 2);
    io->hdr.length = 0;
    assert(!acpi_madt_get_typed_item(madt, ACPI_MADT_TYPE_IOAPIC, 0));
    io->hdr.length = 0xff;
    assert(!acpi_madt_get_typed_item(madt, ACPI_MADT_TYPE_IOAPIC, 0));
    dsdt->length = sizeof(*dsdt)+7;
    uint16_t a, b;
    assert(!acpi_s5_types(dsdt, 0, &a, &b));
    aml[6] = 3; aml[7] = 1; aml[8] = 0;
    memcpy(dsdt+1, aml, 9);
    dsdt->length = sizeof(*dsdt)+9;
    assert(acpi_s5_types(dsdt, 0, &a, &b) && a == 0 && b == 0);
    assert(!acpi_s5_types(dsdt, 1, &a, &b));
    aml[7] = 2;
    memcpy(dsdt+1, aml, 9);
    assert(!acpi_s5_types(dsdt, 0, &a, &b));
    madt->hdr.length = 1;
    assert(!acpi_table_at(phys(madt), "APIC"));
    assert(acpi_load_root(phys(rsdtp), 4) && sdt_count == 1);
    rsdtp->length = sizeof(*rsdtp) - 1;
    assert(!acpi_load_root(phys(rsdtp), 4));
    puts("EFI ACPI fixtures passed");
    return 0;
}
C
${CC:-cc} -std=c99 -Wall -Wextra -Werror -I"$tmp" \
    -I"$root/minix/kernel/arch/i386" "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
