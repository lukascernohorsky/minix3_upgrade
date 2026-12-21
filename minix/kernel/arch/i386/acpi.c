
#include <string.h>

#include "acpi.h"
#include "arch_proto.h"

#include <stddef.h>
#include <stdint.h>

#define MAX_RSDT 256
#define MAX_SDT_SIZE (16U * 1024 * 1024)
#define MAX_RSDP_SIZE 4096
#define SLP_EN_CODE (1U << 13)
#define SLP_TYP_MASK (7U << 10)
#define ACPI_PM1_GBL_RLS (1U << 2)
#define ACPI_HW_REDUCED (1U << 20)

static struct acpi_rsdp acpi_rsdp;
static struct {
	char signature[ACPI_SDT_SIGNATURE_LEN + 1];
	phys_bytes address;
	size_t length;
} sdt_trans[MAX_RSDT];
static unsigned sdt_count;
static u16_t pm1a_cnt_blk, pm1b_cnt_blk, slp_typa, slp_typb;
static int initialized;

/* The early kernel's identity map excludes its high virtual mapping.
 * Do not truncate 64-bit firmware addresses into the 32-bit map. */
static int acpi_address_ok(uint64_t addr, size_t length)
{
	return addr != 0 && addr < kinfo.vir_kern_start &&
	    length <= (uint64_t)kinfo.vir_kern_start - addr;
}

static void *acpi_phys2vir(phys_bytes p)
{
	if (!p)
		return NULL;
	if (!vm_running)
		return (void *)(uintptr_t)p;
	panic("acpi: can't get virtual address of arbitrary physical address");
}

static const struct acpi_sdt_header *acpi_table_at(uint64_t addr,
	const char *signature)
{
	const struct acpi_sdt_header *hdr;
	if (!acpi_address_ok(addr, sizeof(*hdr)))
		return NULL;
	hdr = acpi_phys2vir((phys_bytes)addr);
	if (hdr->length < sizeof(*hdr) || hdr->length > MAX_SDT_SIZE ||
	    !acpi_address_ok(addr, hdr->length) ||
	    (signature && memcmp(hdr->signature, signature, 4)) ||
	    !platform_tbl_checksum_ok((void *)hdr, hdr->length))
		return NULL;
	return hdr;
}

phys_bytes acpi_get_table_base(const char *name)
{
	unsigned i;
	for (i = 0; i < sdt_count; i++)
		if (!memcmp(name, sdt_trans[i].signature, 4))
			return sdt_trans[i].address;
	return 0;
}

size_t acpi_get_table_length(const char *name)
{
	unsigned i;
	for (i = 0; i < sdt_count; i++)
		if (!memcmp(name, sdt_trans[i].signature, 4))
			return sdt_trans[i].length;
	return 0;
}

static void *acpi_madt_get_typed_item(struct acpi_madt_hdr *hdr,
	unsigned char type, unsigned idx)
{
	u8_t *t, *end;
	size_t minimum = type == ACPI_MADT_TYPE_IOAPIC ?
	    sizeof(struct acpi_madt_ioapic) : sizeof(struct acpi_madt_lapic);
	if (hdr->hdr.length < sizeof(*hdr))
		return NULL;
	t = (u8_t *)hdr + sizeof(*hdr);
	end = (u8_t *)hdr + hdr->hdr.length;
	while ((size_t)(end - t) >= sizeof(struct acpi_madt_item_hdr)) {
		struct acpi_madt_item_hdr *item = (void *)t;
		if (item->length < sizeof(*item) || item->length > end - t)
			return NULL;
		if (item->type == type && item->length >= minimum) {
			if (!idx--)
				return t;
		}
		t += item->length;
	}
	return NULL;
}

static int acpi_read_rsdp(phys_bytes addr)
{
	const struct acpi_rsdp *p;
	if (!acpi_address_ok(addr, 20))
		return 0;
	p = acpi_phys2vir(addr);
	if (memcmp(p->signature, "RSD PTR ", 8) ||
	    !platform_tbl_checksum_ok((void *)p, 20))
		return 0;
	memset(&acpi_rsdp, 0, sizeof(acpi_rsdp));
	if (p->revision >= 2) {
		if (!acpi_address_ok(addr, sizeof(*p)) ||
		    p->length < sizeof(*p) || p->length > MAX_RSDP_SIZE ||
		    !acpi_address_ok(addr, p->length) ||
		    !platform_tbl_checksum_ok((void *)p, p->length))
			return 0;
		memcpy(&acpi_rsdp, p, sizeof(*p));
	} else
		memcpy(&acpi_rsdp, p, 20);
	return 1;
}

static phys_bytes acpi_boot_address(const char *p)
{
	phys_bytes address = 0;
	unsigned i;
	if (!p || strlen(p) != 8)
		return 0;
	for (i = 0; i < 8; i++) {
		unsigned digit;
		if (p[i] >= '0' && p[i] <= '9')
			digit = p[i] - '0';
		else if (p[i] >= 'a' && p[i] <= 'f')
			digit = p[i] - 'a' + 10;
		else
			return 0;
		address = (address << 4) | digit;
	}
	return address;
}

static phys_bytes acpi_scan_rsdp(phys_bytes start, phys_bytes end)
{
	phys_bytes addr;
	for (addr = start; addr + 20 <= end; addr += 16)
		if (acpi_read_rsdp(addr))
			return addr;
	return 0;
}

static phys_bytes get_acpi_rsdp(int *from_efi)
{
	phys_bytes addr, ebda_addr;
	u16_t ebda;
	const char *param = env_get("acpirsdp");
	*from_efi = 0;
	if (param) {
		addr = acpi_boot_address(param);
		if (addr && acpi_read_rsdp(addr)) {
			*from_efi = 1;
			return addr;
		}
		printf("ACPI: invalid bootloader RSDP, trying BIOS scan\n");
	}
	/* 40:0e contains a segment, not a 16-bit physical address. */
	memcpy(&ebda, acpi_phys2vir(0x40e), sizeof(ebda));
	ebda_addr = (phys_bytes)ebda << 4;
	if (ebda_addr >= 0x400 && ebda_addr <= 0xa0000 - 0x400) {
		addr = acpi_scan_rsdp(ebda_addr, ebda_addr + 0x400);
		if (addr)
			return addr;
	}
	return acpi_scan_rsdp(0xe0000, 0x100000);
}

/* Read XSDT entries without unaligned loads, and fall back to RSDT
 * if the XSDT cannot be used by this 32-bit kernel. */
static int acpi_load_root(uint64_t addr, unsigned width)
{
	const struct acpi_sdt_header *root, *hdr;
	const u8_t *entries;
	unsigned i, count;
	root = acpi_table_at(addr, width == 8 ? "XSDT" : "RSDT");
	if (!root || (root->length - sizeof(*root)) % width)
		return 0;
	count = (root->length - sizeof(*root)) / width;
	if (!count || count > MAX_RSDT)
		return 0;
	entries = (const u8_t *)(root + 1);
	sdt_count = 0;
	for (i = 0; i < count; i++) {
		uint64_t table_addr = 0;
		memcpy(&table_addr, entries + i * width, width);
		hdr = acpi_table_at(table_addr, NULL);
		if (!hdr)
			continue;
		memcpy(sdt_trans[sdt_count].signature, hdr->signature, 4);
		sdt_trans[sdt_count].signature[4] = 0;
		sdt_trans[sdt_count].address = (phys_bytes)table_addr;
		sdt_trans[sdt_count].length = hdr->length;
		sdt_count++;
	}
	return sdt_count != 0;
}

/* Only the simple constant _S5 package used by the legacy poweroff
 * path is supported here. General AML belongs in the ACPI service. */
static int acpi_aml_sleep_type(const u8_t **ptr, const u8_t *end, u16_t *value)
{
	const u8_t *p = *ptr;
	if (p >= end)
		return 0;
	if (*p == 0 || *p == 1)
		*value = *p++;
	else if (*p == 0x0a && end - p >= 2) {
		*value = p[1];
		p += 2;
	} else
		return 0;
	if (*value > 7)
		return 0;
	*ptr = p;
	return 1;
}

static int acpi_s5_types(const struct acpi_sdt_header *dsdt,
    int has_pm1b, u16_t *a, u16_t *b)
{
	const u8_t *start = (const u8_t *)(dsdt + 1);
	const u8_t *end = (const u8_t *)dsdt + dsdt->length;
	const u8_t *p;
	for (p = start + (start < end); end - p >= 6; p++) {
		const u8_t *q, *pkgend;
		unsigned extra, len, i, count;
		if (memcmp(p, "_S5_", 4) || p[4] != 0x12 ||
		    !(p[-1] == 0x08 ||
		      (p - start >= 2 && p[-2] == 0x08 && p[-1] == 0x5c)))
			continue;
		q = p + 5;
		extra = *q >> 6;
		if ((size_t)(end - q) <= extra)
			continue;
		len = *q & (extra ? 0xf : 0x3f);
		for (i = 0; i < extra; i++)
			len |= (unsigned)q[i + 1] << (4 + 8 * i);
		if (len < extra + 2 || len > (size_t)(end - q))
			continue;
		pkgend = q + len;
		q += extra + 1;
		/* A single sleep type is sufficient only for PM1a-only hardware. */
		count = *q++;
		if (!count || !acpi_aml_sleep_type(&q, pkgend, a))
			continue;
		if (count == 1 && !has_pm1b && q == pkgend) {
			*b = 0;
			return 1;
		}
		if (count >= 2 && acpi_aml_sleep_type(&q, pkgend, b))
			return 1;
	}
	return 0;
}

static void acpi_init_poweroff(void)
{
	const struct acpi_fadt_header *fadt;
	const struct acpi_sdt_header *dsdt = NULL;
	u16_t a, b;
	fadt = acpi_phys2vir(acpi_get_table_base("FACP"));
	if (!fadt || fadt->hdr.length < offsetof(struct acpi_fadt_header, flags)
	    + sizeof(fadt->flags) || (fadt->flags & ACPI_HW_REDUCED) ||
	    !fadt->pm1a_cnt_blk || fadt->pm1a_cnt_blk > 0xffff ||
	    fadt->pm1b_cnt_blk > 0xffff || fadt->pm1_cnt_len < 2)
		return;
	if (fadt->hdr.length >= offsetof(struct acpi_fadt_header, xdsdt)
	    + sizeof(fadt->xdsdt))
		dsdt = acpi_table_at(fadt->xdsdt, "DSDT");
	if (!dsdt)
		dsdt = acpi_table_at(fadt->dsdt, "DSDT");
	if (!dsdt || !acpi_s5_types(dsdt, fadt->pm1b_cnt_blk != 0, &a, &b))
		return;
	pm1a_cnt_blk = fadt->pm1a_cnt_blk;
	pm1b_cnt_blk = fadt->pm1b_cnt_blk;
	slp_typa = a << 10;
	slp_typb = b << 10;
}

void acpi_init(void)
{
	phys_bytes addr;
	int from_efi, xsdt = 0;
	if (initialized)
		return;
	initialized = 1;
	machine.acpi_rsdp = 0;
	addr = get_acpi_rsdp(&from_efi);
	if (addr) {
		if (acpi_rsdp.revision >= 2)
			xsdt = acpi_load_root(acpi_rsdp.xsdt_addr, 8);
		if (xsdt || acpi_load_root(acpi_rsdp.rsdt_addr, 4)) {
			machine.acpi_rsdp = addr;
			printf("ACPI: %s RSDP, %s, %u valid tables\n",
			    from_efi ? "UEFI" : "BIOS", xsdt ? "XSDT" : "RSDT",
			    sdt_count);
			acpi_init_poweroff();
			printf("ACPI: S5 %s\n", pm1a_cnt_blk ? "ready" : "unavailable");
			return;
		}
	}
	sdt_count = 0;
	printf("WARNING : Cannot configure ACPI\n");
}

struct acpi_madt_ioapic * acpi_get_ioapic_next(void)
{
	static unsigned idx = 0;
	static struct acpi_madt_hdr * madt_hdr;

	struct acpi_madt_ioapic * ret;

	if (idx == 0) {
		madt_hdr = (struct acpi_madt_hdr *)
			acpi_phys2vir(acpi_get_table_base("APIC"));
		if (madt_hdr == NULL)
			return NULL;
	}

	ret = (struct acpi_madt_ioapic *)
		acpi_madt_get_typed_item(madt_hdr, ACPI_MADT_TYPE_IOAPIC, idx);
	while (ret && (!ret->address || (ret->address & 0xfff))) {
		idx++;
		ret = (struct acpi_madt_ioapic *)
		    acpi_madt_get_typed_item(madt_hdr, ACPI_MADT_TYPE_IOAPIC, idx);
	}
	if (ret)
		idx++;
	return ret;
}

struct acpi_madt_lapic * acpi_get_lapic_next(void)
{
	static unsigned idx = 0;
	static struct acpi_madt_hdr * madt_hdr;

	struct acpi_madt_lapic * ret;

	if (idx == 0) {
		madt_hdr = (struct acpi_madt_hdr *)
			acpi_phys2vir(acpi_get_table_base("APIC"));
		if (madt_hdr == NULL)
			return NULL;
	}

	for (;;) {
		ret = (struct acpi_madt_lapic *)
			acpi_madt_get_typed_item(madt_hdr,
					ACPI_MADT_TYPE_LAPIC, idx);
		if (!ret)
			break;

		idx++;

		/* report only usable CPUs */
		if (ret->flags & 1)
			break;
	}

	return ret;
}

void __k_unpaged_acpi_poweroff(void)
{
	/* NO OP poweroff symbol*/
}

void acpi_poweroff(void)
{
	u16_t cnta, cntb = 0;
	const unsigned clear = SLP_TYP_MASK | SLP_EN_CODE | ACPI_PM1_GBL_RLS;

	if (pm1a_cnt_blk == 0)
		return;

	cnta = (inw(pm1a_cnt_blk) & ~clear) | slp_typa;
	if (pm1b_cnt_blk != 0)
		cntb = (inw(pm1b_cnt_blk) & ~clear) | slp_typb;

	/* Program both sleep types before asserting either sleep enable. */
	outw(pm1a_cnt_blk, cnta);
	if (pm1b_cnt_blk != 0)
		outw(pm1b_cnt_blk, cntb);
	outw(pm1a_cnt_blk, cnta | SLP_EN_CODE);
	if (pm1b_cnt_blk != 0)
		outw(pm1b_cnt_blk, cntb | SLP_EN_CODE);
}
