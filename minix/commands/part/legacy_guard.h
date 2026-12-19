#ifndef MINIX_LEGACY_GUARD_H
#define MINIX_LEGACY_GUARD_H

/*
 * MBR-only tools must not interpret a protective/hybrid MBR or a
 * recognizable damaged GPT as free space. Do not require valid GPT CRCs:
 * an invalid table is a reason to stop, not permission to overwrite it.
 *
 * The old editor and autopart use signed int sectors in several paths.
 * Keep their capacity limit separate from the 64-bit GPT writer.
 */
#include <sys/types.h>
#include <sys/stat.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>
#include <errno.h>

#define LEGACY_SECTOR 512U
#define LEGACY_MAX_SECTORS UINT64_C(2147483647)

enum legacy_guard_result {
	LEGACY_OK, LEGACY_GPT, LEGACY_ESP, LEGACY_UNSAFE
};

static inline enum legacy_guard_result
legacy_guard_scan(int fd, uint64_t size)
{
	unsigned char sector[LEGACY_SECTOR];
	uint64_t last;
	int i, has_esp = 0;

	if (size % LEGACY_SECTOR != 0 || size / LEGACY_SECTOR < 2 ||
	    size / LEGACY_SECTOR > LEGACY_MAX_SECTORS ||
	    (uint64_t)(off_t)size != size)
		return LEGACY_UNSAFE;

	if (pread(fd, sector, sizeof(sector), 0) != (ssize_t)sizeof(sector))
		return LEGACY_UNSAFE;
	for (i = 0; i < 4; i++) {
		/* Even a protective entry with a damaged MBR signature is
		 * enough evidence to refuse legacy partition editing. */
		if (sector[450 + 16 * i] == 0xee)
			return LEGACY_GPT;
		if (sector[450 + 16 * i] == 0xef)
			has_esp = 1;
	}
	if (has_esp && sector[510] == 0x55 && sector[511] == 0xaa)
		return LEGACY_ESP;

	/* Check the two standard GPT header locations even if the MBR
	 * has been zeroed or replaced by an ordinary partition table. */
	if (pread(fd, sector, sizeof(sector), LEGACY_SECTOR) != (ssize_t)sizeof(sector))
		return LEGACY_UNSAFE;
	if (memcmp(sector, "EFI PART", 8) == 0)
		return LEGACY_GPT;
	last = size - LEGACY_SECTOR;
	if (pread(fd, sector, sizeof(sector), (off_t)last) != (ssize_t)sizeof(sector))
		return LEGACY_UNSAFE;
	if (memcmp(sector, "EFI PART", 8) == 0)
		return LEGACY_GPT;

	return LEGACY_OK;
}

/* Detect a changed MBR/EBR between read and commit. Not a lock against
 * concurrent raw writers, but prevents committing stale editor contents. */
static inline int
legacy_guard_same_sector(int fd, uint64_t lba, const unsigned char *original)
{
	unsigned char sector[LEGACY_SECTOR];

	if (lba >= LEGACY_MAX_SECTORS)
		return 0;
	return pread(fd, sector, sizeof(sector),
	    (off_t)(lba * LEGACY_SECTOR)) == (ssize_t)sizeof(sector) &&
	    memcmp(sector, original, sizeof(sector)) == 0;
}

/* Adapt to the disk driver, not to the CHS geometry guessed by part.
 * Explicit partition minors are not safe roots of an MBR editor:
 * select the whole disk and use its nested-partition navigation instead.
 */
#if defined(__minix) || defined(__minix__)
#include <sys/ioctl.h>
#include <minix/partition.h>
#include <minix/const.h>

static inline enum legacy_guard_result
legacy_guard_device(int fd)
{
	struct stat st;
	struct part_geom geo;

	if (fstat(fd, &st) < 0)
		return LEGACY_UNSAFE;
	if (S_ISREG(st.st_mode)) {
		if (st.st_size < 0)
			return LEGACY_UNSAFE;
		return legacy_guard_scan(fd, (uint64_t)st.st_size);
	}
	if ((!S_ISBLK(st.st_mode) && !S_ISCHR(st.st_mode)) ||
	    ioctl(fd, DIOCGETP, &geo) < 0 || geo.base != 0)
		return LEGACY_UNSAFE;
	return legacy_guard_scan(fd, geo.size);
}
#endif

static inline const char *
legacy_guard_reason(enum legacy_guard_result result)
{
	switch (result) {
	case LEGACY_GPT: return "GPT metadata detected; use GPT-aware setup";
	case LEGACY_ESP: return "EFI partition detected; use setup -U for native MINIX";
	default: return "unverified or unsupported whole-disk geometry/metadata";
	}
}

#endif
