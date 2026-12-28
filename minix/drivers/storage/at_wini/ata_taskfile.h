#ifndef _DRIVERS_ATA_TASKFILE_H
#define _DRIVERS_ATA_TASKFILE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define ATA_TF_SECTOR_BYTES 512U
#define ATA_TF_LBA28_COUNT (UINT64_C(1) << 28)
#define ATA_TF_LBA48_COUNT (UINT64_C(1) << 48)
#define ATA_TF_LBA48_PREFERENCE UINT64_C(0x0f000000)
#define ATA_TF_MAX_SECTORS 256U

/* Task-file bytes in bus order. The service performs the actual port
 * operations; the common planner does not touch hardware or DMA. */
struct command {
	uint8_t precomp, count, sector, cyl_lo, cyl_hi, ldh, command;
	uint8_t count_prev, sector_prev, cyl_lo_prev, cyl_hi_prev;
};

struct ata_taskfile_geometry {
	uint64_t sectors;
	unsigned cylinders, heads, sectors_per_track;
	bool lba, lba48;
};

enum ata_identify_result {
	ATA_IDENTIFY_INVALID,
	ATA_IDENTIFY_UNSUPPORTED_LOGICAL_SECTOR,
	ATA_IDENTIFY_OK
};

/* Decode one actual ATA IDENTIFY block (little-endian 16-bit words).
 * The fixed-512 logical-sector driver accepts 512e, not 4Kn. */
enum ata_identify_result ata_taskfile_identify(const uint8_t *, size_t,
    struct ata_taskfile_geometry *);

/* Validate a whole/partition byte interval before any offset addition. */
bool ata_taskfile_partition(uint64_t, uint64_t, uint64_t);
bool ata_taskfile_block(uint64_t, uint64_t, uint64_t, uint64_t, uint64_t *);

/* Plan one existing PIO or DMA ATA command. Check the full requested
 * sector interval, use 48-bit addressing when needed/supported, preserve
 * the legacy 256-sector count convention and CHS geometry. Outputs
 * are untouched on error. */
bool ata_taskfile_plan(const struct ata_taskfile_geometry *, unsigned ldh,
    uint64_t sector, unsigned count, bool write, bool dma,
    struct command *, bool *);

#endif /* !_DRIVERS_ATA_TASKFILE_H */
