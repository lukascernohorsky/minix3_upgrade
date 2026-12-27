#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "pci_prt.h"

static void
put32(unsigned char *p, uint32_t v)
{
	memcpy(p, &v, sizeof(v));
}

static void
put64(unsigned char *p, uint64_t v)
{
	memcpy(p, &v, sizeof(v));
}

int main(void)
{
	unsigned char raw[121], *p = raw + 1; /* deliberately unaligned */
	struct pci_prt_entry entry;
	struct pci_prt_table table;
	size_t pos, i;
	unsigned dev, pin, mode;
	const uint64_t address = (UINT64_C(31) << 16) | 0xffffU;

	/* Two records: direct 24-byte and named 40-byte, plus a full
	 * 24-byte terminator. All bytes beyond the named NUL are bounded. */
	memset(raw, 0, sizeof(raw));
	put32(p, 24);
	put32(p + 4, 3);
	put64(p + 8, address);
	put32(p + 16, 254);
	put32(p + 24, 40);
	put64(p + 32, UINT64_C(9) << 16);
	put32(p + 40, 1);
	memset(p + 44, 'x', 19); /* NUL at final allowed byte */
	assert(pci_prt_validate(p, 88));
	pos = 0;
	assert(pci_prt_next(p, 88, &pos, &entry) == PCI_PRT_ENTRY);
	assert(pos == 24 && entry.address == address && entry.pin == 3 &&
	    entry.source_index == 254 && entry.source_offset == 20 &&
	    p[entry.source_offset] == 0);
	assert(pci_prt_next(p, 88, &pos, &entry) == PCI_PRT_ENTRY);
	assert(pos == 64 && entry.address == (UINT64_C(9) << 16) &&
	    entry.source_index == 1 && entry.source_offset == 44 &&
	    strlen((const char *)p + entry.source_offset) == 19);
	assert(pci_prt_next(p, 88, &pos, &entry) == PCI_PRT_END && pos == 64);
	for (i = 0; i < 88; i++)
		assert(!pci_prt_validate(p, i));
	puts("PASS: native unaligned direct/named rows and every truncated length");

	p[63] = 'x'; /* NUL exists only in subsequent row, not this source. */
	assert(!pci_prt_validate(p, 88));
	p[63] = 0;
	put32(p + 24, 41);
	assert(!pci_prt_validate(p, 88));
	put32(p + 24, UINT32_MAX);
	assert(!pci_prt_validate(p, 88));
	put32(p + 24, 20);
	assert(!pci_prt_validate(p, 88));
	put32(p + 24, 40);
	p[87] = 1; /* nonzero data after zero Length is not a terminator. */
	assert(!pci_prt_validate(p, 88));
	p[87] = 0;
	pos = 24;
	put32(p + 24, 1);
	entry.address = UINT64_MAX;
	assert(pci_prt_next(p, 88, &pos, &entry) == PCI_PRT_BAD);
	assert(pos == 24 && entry.address == UINT64_MAX);
	pos = SIZE_MAX;
	assert(pci_prt_next(p, 88, &pos, &entry) == PCI_PRT_BAD);
	pos = 1;
	assert(pci_prt_next(p, 88, &pos, &entry) == PCI_PRT_BAD);
	assert(!pci_prt_validate(p + 64, 25));
	assert(!pci_prt_validate(NULL, 88));
	puts("PASS: malformed lengths, row-local NUL, terminator and cursor rejection");

	dev = 77;
	assert(pci_prt_device(address, &dev) && dev == 31);
	assert(pci_prt_device((UINT64_C(31) << 16) | 7, &dev) && dev == 31);
	assert(!pci_prt_device((UINT64_C(1) << 48) | 0xffff, &dev) && dev == 31);
	assert(!pci_prt_device(UINT64_C(32) << 16, &dev) && dev == 31);
	assert(!pci_prt_device(8, &dev) && dev == 31);
	assert(!pci_prt_device(0xfffe, &dev) && dev == 31);
	puts("PASS: full 64-bit address and legal function/wildcard bounds");

	pci_prt_table_init(&table);
	for (dev = 0; dev < PCI_PRT_DEVICES; dev++)
		for (pin = 0; pin < PCI_PRT_PINS; pin++) {
			assert(pci_prt_table_get(&table, dev, pin, &mode) == -1 && mode == 0);
			assert(pci_prt_table_record(&table, (uint64_t)dev << 16, pin,
			    16 + dev, pin));
			assert(pci_prt_table_record(&table, ((uint64_t)dev << 16) | 0xffff,
			    pin, 16 + dev, pin));
			assert(pci_prt_table_get(&table, dev, pin, &mode) ==
			    (int)(16 + dev) && mode == pin);
		}
	assert(!pci_prt_table_record(&table, 0, 0, 255, 0));
	assert(!pci_prt_table_record(&table, 0, 0, 16, 4));
	assert(!pci_prt_table_record(&table, UINT64_C(1) << 48, 0, 17, 0));
	assert(pci_prt_table_get(&table, 0, 0, &mode) == 16 && mode == 0);
	assert(!pci_prt_table_record(&table, 1, 0, 17, 0));
	assert(!pci_prt_table_record(&table, 0xffff, 0, 16, 0));
	assert(pci_prt_table_get(&table, 0, 0, &mode) == -1 && mode == 0);
	assert(!pci_prt_table_record(&table, 0, 1, 16, 2));
	assert(pci_prt_table_get(&table, 0, 1, &mode) == -1 && mode == 0);
	assert(pci_prt_table_get(&table, 0, 2, &mode) == 16 && mode == 2);
	pci_prt_table_unavailable(&table, 0, 2);
	assert(!pci_prt_table_record(&table, 0, 2, 16, 2));
	assert(pci_prt_table_get(&table, 0, 2, &mode) == -1 && mode == 0);
	assert(pci_prt_table_get(&table, 32, 0, &mode) == -1 && mode == 0);
	assert(pci_prt_table_get(&table, 0, 4, &mode) == -1 && mode == 0);
	puts("PASS: 128 independent slots, duplicate agreement/conflict, unavailable route");

	return 0;
}
