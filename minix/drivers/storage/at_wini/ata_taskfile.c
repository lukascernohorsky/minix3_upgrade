/*
 * Device-independent ATA IDENTIFY/CHS/LBA task-file decoding.
 * No controller, IRQ, PCI bus mastering or DMA ownership operations.
 */
#include "ata_taskfile.h"

#define TF_LDH_DEFAULT 0xa0U
#define TF_LDH_DEVICE 0x10U
#define TF_LDH_LBA 0x40U
#define TF_PIO_READ 0x20U
#define TF_PIO_WRITE 0x30U
#define TF_DMA_READ 0xc8U
#define TF_DMA_WRITE 0xcaU
#define TF_PIO_READ_EXT 0x24U
#define TF_PIO_WRITE_EXT 0x34U
#define TF_DMA_READ_EXT 0x25U
#define TF_DMA_WRITE_EXT 0x35U

/* ATA IDENTIFY word flags; same definitions are used for SATA IDENTIFY. */
#define ID_VALID_MASK 0xc000U
#define ID_VALID 0x4000U
#define ID_LBA 0x0200U
#define ID_LBA48 0x0400U
#define ID_LONG_LOGICAL 0x1000U

static unsigned
word(const uint8_t *id, unsigned index)
{
	return (unsigned)id[2 * index] | ((unsigned)id[2 * index + 1] << 8);
}

static uint64_t
words(const uint8_t *id, unsigned first, unsigned count)
{
	uint64_t value = 0;
	unsigned i;

	for (i = 0; i < count; ++i)
		value |= (uint64_t)word(id, first + i) << (16U * i);
	return value;
}

static bool
valid_chs(const struct ata_taskfile_geometry *g)
{
	return g->cylinders > 0 && g->cylinders <= 65535U &&
	    g->heads > 0 && g->heads <= 16U &&
	    g->sectors_per_track > 0 && g->sectors_per_track <= 255U;
}

enum ata_identify_result
ata_taskfile_identify(const uint8_t *id, size_t bytes,
    struct ata_taskfile_geometry *out)
{
	struct ata_taskfile_geometry g = { 0, 0, 0, 0, false, false };
	uint64_t chs = 0, lba28;
	unsigned general, ss, support;
	bool chs_valid;

	if (!id || !out || bytes != ATA_TF_SECTOR_BYTES)
		return ATA_IDENTIFY_INVALID;
	general = word(id, 0);
	/* Reject packet/non-ATA, incomplete and floating IDENTIFY data. */
	if ((general & 0x8004U) || general == 0xffffU)
		return ATA_IDENTIFY_INVALID;

	/* Word 106 bits 15:14 indicate validity. Bit 13 alone describes
	 * multiple logical sectors per physical sector (512e), not 4Kn.
	 * With bit 12 set, words 117/118 describe a *longer* logical sector.
	 * Do not issue fixed-512 I/O for that device, even malformed lengths. */
	ss = word(id, 106);
	if ((ss & (ID_VALID_MASK | ID_LONG_LOGICAL)) ==
	    (ID_VALID | ID_LONG_LOGICAL))
		return ATA_IDENTIFY_UNSUPPORTED_LOGICAL_SECTOR;

	g.cylinders = word(id, 1);
	g.heads = word(id, 3);
	g.sectors_per_track = word(id, 6);
	chs_valid = valid_chs(&g);
	if (chs_valid)
		chs = (uint64_t)g.cylinders * g.heads * g.sectors_per_track;

	support = word(id, 83);
	g.lba48 = (word(id, 49) & ID_LBA) &&
	    (support & (ID_VALID_MASK | ID_LBA48)) == (ID_VALID | ID_LBA48);
	if (g.lba48) {
		g.sectors = words(id, 100, 4);
		if (!g.sectors || g.sectors > ATA_TF_LBA48_COUNT)
			return ATA_IDENTIFY_INVALID;
		g.lba = true;
	} else if ((word(id, 49) & ID_LBA) &&
	    (!chs_valid || chs > UINT64_C(512) * 1024 * 2)) {
		/* Preserve the legacy small-disk CHS preference, but modern
		 * devices without CHS geometry still use their valid LBA count. */
		lba28 = words(id, 60, 2);
		if (!lba28 || lba28 > ATA_TF_LBA28_COUNT)
			return ATA_IDENTIFY_INVALID;
		g.sectors = lba28;
		g.lba = true;
	} else {
		if (!chs_valid)
			return ATA_IDENTIFY_INVALID;
		g.sectors = chs;
	}

	if (g.lba && !chs_valid) {
		/* Compatibility geometry only, not a CHS I/O address source.
		 * Keep the historic part_geom representation bounded. */
		/* Avoid a 64-bit divide on i386: cap the compatibility
		 * value before the safe, bounded conversion to uint32_t. */
		uint32_t cylinders = g.sectors >= UINT64_C(65535) * 16U * 63U ?
		    65535U : (uint32_t)g.sectors / (16U * 63U);
		g.cylinders = cylinders ? cylinders : 1U;
		g.heads = 16;
		g.sectors_per_track = 63;
	}
	*out = g;
	return ATA_IDENTIFY_OK;
}

bool
ata_taskfile_partition(uint64_t disk_bytes, uint64_t base, uint64_t bytes)
{
	return disk_bytes && !(disk_bytes % ATA_TF_SECTOR_BYTES) &&
	    !(base % ATA_TF_SECTOR_BYTES) && !(bytes % ATA_TF_SECTOR_BYTES) &&
	    disk_bytes <= ATA_TF_LBA48_COUNT * ATA_TF_SECTOR_BYTES &&
	    base <= disk_bytes && bytes <= disk_bytes - base;
}

bool
ata_taskfile_block(uint64_t disk_bytes, uint64_t base, uint64_t bytes,
    uint64_t position, uint64_t *block)
{
	if (!block || !ata_taskfile_partition(disk_bytes, base, bytes) ||
	    position >= bytes || position % ATA_TF_SECTOR_BYTES)
		return false;
	/* Extent validation makes this addition representable. */
	*block = (base + position) / ATA_TF_SECTOR_BYTES;
	return true;
}

bool
ata_taskfile_plan(const struct ata_taskfile_geometry *g, unsigned ldh,
    uint64_t sector, unsigned count, bool write, bool dma,
    struct command *out, bool *extended)
{
	struct command cmd = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
	uint64_t last;
	uint32_t per_cylinder, chs_sector, cylinder, head, sec;
	bool ext = false;

	if (!g || !out || !extended ||
	    (ldh & ~(TF_LDH_DEVICE | TF_LDH_LBA)) != TF_LDH_DEFAULT ||
	    ((ldh & TF_LDH_LBA) != 0) != g->lba ||
	    !count || count > ATA_TF_MAX_SECTORS || !g->sectors ||
	    sector >= g->sectors || count > g->sectors - sector)
		return false;
	last = sector + count - 1U;
	cmd.count = (uint8_t)count;
	cmd.ldh = (uint8_t)ldh;
	cmd.command = dma ? (write ? TF_DMA_WRITE : TF_DMA_READ) :
	    (write ? TF_PIO_WRITE : TF_PIO_READ);

	if (g->lba) {
		if (g->sectors > (g->lba48 ? ATA_TF_LBA48_COUNT :
		    ATA_TF_LBA28_COUNT))
			return false;
		ext = g->lba48 && last >= ATA_TF_LBA48_PREFERENCE;
		if (!ext && last >= ATA_TF_LBA28_COUNT)
			return false;
		cmd.sector = (uint8_t)sector;
		cmd.cyl_lo = (uint8_t)(sector >> 8);
		cmd.cyl_hi = (uint8_t)(sector >> 16);
		if (ext) {
			cmd.count_prev = (uint8_t)(count >> 8);
			cmd.sector_prev = (uint8_t)(sector >> 24);
			cmd.cyl_lo_prev = (uint8_t)(sector >> 32);
			cmd.cyl_hi_prev = (uint8_t)(sector >> 40);
			cmd.command = dma ? (write ? TF_DMA_WRITE_EXT : TF_DMA_READ_EXT) :
			    (write ? TF_PIO_WRITE_EXT : TF_PIO_READ_EXT);
		} else
			cmd.ldh |= (uint8_t)((sector >> 24) & 0x0fU);
	} else {
		if (g->lba48 || !valid_chs(g))
			return false;
		per_cylinder = (uint32_t)g->heads * g->sectors_per_track;
		/* Maximum legal CHS geometry is 65535*16*255 < 2^32.
		 * Convert only in this bounded CHS branch; never for LBA. */
		if (g->sectors > (uint32_t)g->cylinders * per_cylinder)
			return false;
		chs_sector = (uint32_t)sector;
		cylinder = chs_sector / per_cylinder;
		head = (chs_sector % per_cylinder) / g->sectors_per_track;
		sec = chs_sector % g->sectors_per_track;
		cmd.sector = (uint8_t)(sec + 1);
		cmd.cyl_lo = (uint8_t)cylinder;
		cmd.cyl_hi = (uint8_t)(cylinder >> 8);
		cmd.ldh |= (uint8_t)head;
	}

	*out = cmd;
	*extended = ext;
	return true;
}
