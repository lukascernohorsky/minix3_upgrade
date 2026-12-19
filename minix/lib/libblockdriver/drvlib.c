/* IBM device driver utility functions.			Author: Kees J. Bot
 *								7 Dec 1995
 * Entry point:
 *   partition:	partition a disk to the partition table(s) on it.
 */

#include <minix/blockdriver.h>
#include <minix/drvlib.h>
#include <unistd.h>
#include <stdint.h>
#include <minix/gpt_layout.h>

#define MAX_EBR_HOPS 128

/* Extended partition? */
#define ext_part(s)	((s) == 0x05 || (s) == 0x0F)

static void parse_part_table(struct blockdriver *bdp, int device,
	int style, int atapi, u8_t *tmp_buf);

static void extpartition(struct blockdriver *bdp, int extdev,
	u8_t *tmp_buf);

static int get_part_table(struct blockdriver *bdp, int device,
	uint64_t offset, struct part_entry *table, u8_t *tmp_buf);

static void sort(struct part_entry *table);

/* Use the per-request DMA buffer for each blockdriver transfer. GPT
 * tables themselves are ordinary heap memory and are never DMA targets. */
struct gpt_io {
  struct blockdriver *bdp;
  int device;
  uint64_t sectors;
  u8_t *tmp_buf;
};

static int read_gpt_blocks(void *ctx, uint64_t lba, void *data, size_t bytes)
{
  struct gpt_io *io = ctx;
  uint8_t *p = data;
  iovec_t iov;
  ssize_t r;

  if (bytes % SECTOR_SIZE || lba >= io->sectors ||
      bytes / SECTOR_SIZE > io->sectors - lba)
	return 0;
  while (bytes) {
	iov.iov_addr = (vir_bytes)io->tmp_buf;
	iov.iov_size = bytes > CD_SECTOR_SIZE ? CD_SECTOR_SIZE : bytes;
	r = (*io->bdp->bdr_transfer)(io->device, FALSE,
	    lba * SECTOR_SIZE, SELF, &iov, 1, BDEV_NOFLAGS);
	if (r < 0 || (size_t)r != iov.iov_size)
		return 0;
	memcpy(p, io->tmp_buf, iov.iov_size);
	p += iov.iov_size;
	bytes -= iov.iov_size;
	lba += iov.iov_size / SECTOR_SIZE;
  }
  return 1;
}

static void map_gpt(struct blockdriver *bdp, int parent, int firstminor,
    uint64_t sectors, u8_t *tmp_buf)
{
  struct gpt_io io = { bdp, parent, sectors, tmp_buf };
  struct minix_gpt g;
  struct device *dev[NR_PARTITIONS];
  const uint8_t *p;
  unsigned i;
  uint64_t first, count;

  if (!minix_gpt_scan(read_gpt_blocks, &io, sectors, &g))
	return;

  /* The historical ABI has only four primary partition minors per disk.
   * GPT slots 1..4 map directly to p0..p3, including holes. Never alias
   * higher numbered entries by compacting or silently hiding them. */
  for (i = NR_PARTITIONS; i < g.count; i++)
	if (minix_gpt_nonzero(g.entries+(size_t)i*g.stride,16))
		goto done;
  for (i = 0; i < NR_PARTITIONS; i++) {
	dev[i] = (*bdp->bdr_part)(firstminor+i);
	if (!dev[i])
		goto done;
  }
  for (i = 0; i < NR_PARTITIONS && i < g.count; i++) {
	p = g.entries+(size_t)i*g.stride;
	if (!minix_gpt_nonzero(p,16))
		continue;
	first = minix_gpt_le64(p+32);
	count = minix_gpt_le64(p+40) - first + 1;
	dev[i]->dv_base = first * SECTOR_SIZE;
	dev[i]->dv_size = count * SECTOR_SIZE;
  }
done:
  minix_gpt_release(&g);
}

/*============================================================================*
 *				partition				      *
 *============================================================================*/
void partition(
	struct blockdriver *bdp,	/* device dependent entry points */
	int device,             	/* device to partition */
	int style,              	/* partitioning style: floppy, primary, sub. */
	int atapi               	/* atapi device */
)
{
/* This routine is called on first open to initialize the partition tables
 * of a device.
 */
  u8_t *tmp_buf;

  if ((*bdp->bdr_part)(device) == NULL)
	return;

  /* For multithreaded drivers, multiple partition() calls may be made on
   * different devices in parallel. Hence we need a separate temporary buffer
   * for each request.
   */
  if (!(tmp_buf = alloc_contig(CD_SECTOR_SIZE, AC_ALIGN4K, NULL))) {
	printf("partition: unable to allocate temporary buffer\n");
	return;
  }

  parse_part_table(bdp, device, style, atapi, tmp_buf);

  free_contig(tmp_buf, CD_SECTOR_SIZE);
}

/*============================================================================*
 *				parse_part_table			      *
 *============================================================================*/
static void parse_part_table(
	struct blockdriver *bdp,	/* device dependent entry points */
	int device,             	/* device to partition */
	int style,              	/* partitioning style: floppy, primary, sub. */
	int atapi,              	/* atapi device */
	u8_t *tmp_buf           	/* temporary buffer */
)
{
/* This routine reads and parses a partition table.  It may be called
 * recursively.  It makes sure that each partition falls safely within the
 * device's limits.  Depending on the partition style we are either making
 * floppy partitions, primary partitions or subpartitions.  Only primary
 * partitions are sorted, because they are shared with other operating
 * systems that expect this.
 */
  struct part_entry table[NR_PARTITIONS], *pe;
  int disk, par, parent = device, subdev;
  struct device *dv;
  uint64_t base, sectors, first, count;

  /* Get geometry before changing minors or making recursive calls. */
  if ((dv = (*bdp->bdr_part)(parent)) == NULL)
	return;
  base = dv->dv_base / SECTOR_SIZE;
  sectors = dv->dv_size / SECTOR_SIZE;
  if (dv->dv_base % SECTOR_SIZE || dv->dv_size % SECTOR_SIZE ||
      base > UINT64_MAX / SECTOR_SIZE - sectors)
	return;

  switch (style) {
  case P_FLOPPY:
	device += MINOR_fd0p0;
	break;
  case P_PRIMARY:
	device += 1;
	break;
  case P_SUB:
	disk = device / DEV_PER_DRIVE;
	par = device % DEV_PER_DRIVE - 1;
	device = MINOR_d0p0s0 + (disk * NR_PARTITIONS + par) * NR_PARTITIONS;
	break;
  default:
	return;
  }

  /* An invalid or empty replacement medium must not retain old minors.
   * Invalidate both levels before reading its partition table. */
  for (par = 0; par < NR_PARTITIONS; par++) {
	if ((dv = (*bdp->bdr_part)(device + par)) != NULL)
		dv->dv_base = dv->dv_size = 0;
	if (style == P_PRIMARY) {
		subdev = MINOR_d0p0s0 +
		    ((parent / DEV_PER_DRIVE) * NR_PARTITIONS + par) *
		    NR_PARTITIONS;
		for (disk = 0; disk < NR_PARTITIONS; disk++)
			if ((dv = (*bdp->bdr_part)(subdev + disk)) != NULL)
				dv->dv_base = dv->dv_size = 0;
	}
  }
  if (!sectors || !get_part_table(bdp, parent, 0, table, tmp_buf))
	return;

  if (style == P_PRIMARY) {
	/* Protective MBR: use verified GPT, never its protective range.
	 * Direct GPT partitions are not recursively treated as MBR minors. */
	for (par = 0; par < NR_PARTITIONS; par++)
		if (table[par].sysind == 0xee) {
			if (!base && !atapi)
				map_gpt(bdp, parent, device, sectors, tmp_buf);
			return;
		}
	sort(table);
  }

  for (par = 0; par < NR_PARTITIONS; par++) {
	pe = &table[par];
	first = pe->lowsec;
	count = pe->size;
	/* GPT protective entries must not expose the entire GPT disk as
	 * a writable MBR partition. A GPT parser may handle them separately.
	 * MBR and MINIX subpartition addresses are absolute disk LBAs. */
	if (pe->sysind == NO_PART || pe->sysind == 0xee || !count ||
	    first < base || first - base >= sectors ||
	    count > sectors - (first - base))
		continue;
	if ((dv = (*bdp->bdr_part)(device + par)) == NULL)
		continue;
	dv->dv_base = first * SECTOR_SIZE;
	dv->dv_size = count * SECTOR_SIZE;

	if (style == P_PRIMARY) {
		if (pe->sysind == MINIX_PART)
			parse_part_table(bdp, device + par, P_SUB, atapi,
				tmp_buf);
		if (ext_part(pe->sysind))
			extpartition(bdp, device + par, tmp_buf);
	}
  }
}

/*============================================================================*
 *				extpartition				      *
 *============================================================================*/
static void extpartition(
	struct blockdriver *bdp,
	int extdev,
	u8_t *tmp_buf
)
{
  struct part_entry table[NR_PARTITIONS], *pe;
  struct device *dv;
  uint64_t extbase, sectors, offset = 0, next, start, size;
  uint64_t seen[MAX_EBR_HOPS];
  struct { uint64_t first, count; } logical[NR_PARTITIONS];
  unsigned hops = 0, found = 0, i, j;
  int disk, par, subdev;

  if ((dv = (*bdp->bdr_part)(extdev)) == NULL)
	return;
  extbase = dv->dv_base / SECTOR_SIZE;
  sectors = dv->dv_size / SECTOR_SIZE;
  disk = extdev / DEV_PER_DRIVE;
  par = extdev % DEV_PER_DRIVE - 1;
  subdev = MINOR_d0p0s0 + (disk * NR_PARTITIONS + par) * NR_PARTITIONS;

  /* EBR links are relative to the extended partition; logical data
   * addresses are relative to the current EBR. Never publish results
   * from a cyclic, ambiguous or out-of-range chain. */
  do {
	if (hops == MAX_EBR_HOPS || offset >= sectors)
		return;
	for (i = 0; i < hops; i++)
		if (seen[i] == offset)
			return;
	seen[hops++] = offset;
	if (!get_part_table(bdp, extdev, offset, table, tmp_buf))
		return;

	next = 0;
	for (i = 0; i < NR_PARTITIONS; i++) {
		pe = &table[i];
		if (pe->sysind == NO_PART)
			continue;
		if (ext_part(pe->sysind)) {
			if (next || !pe->lowsec || pe->lowsec >= sectors ||
			    !pe->size || pe->size > sectors - pe->lowsec)
				return;
			next = pe->lowsec;
			continue;
		}
		if (pe->sysind == 0xee || found == NR_PARTITIONS ||
		    !pe->lowsec || !pe->size || pe->lowsec >= sectors - offset)
			return;
		start = offset + pe->lowsec;
		size = pe->size;
		if (size > sectors - start)
			return;
		for (j = 0; j < found; j++)
			if (start < logical[j].first + logical[j].count &&
			    logical[j].first < start + size)
				return;
		logical[found].first = start;
		logical[found++].count = size;
	}
	/* Keep the established four-subminor limit. More valid logical
	 * partitions require a new minor namespace, not silent aliasing. */
	if (found == NR_PARTITIONS && next)
		return;
	offset = next;
  } while (offset);

  /* EBR sectors themselves must not be inside an exposed data partition. */
  for (i = 0; i < found; i++)
	for (j = 0; j < hops; j++)
		if (seen[j] >= logical[i].first &&
		    seen[j] - logical[i].first < logical[i].count)
			return;
  for (i = 0; i < found; i++) {
	if ((dv = (*bdp->bdr_part)(subdev + i)) != NULL) {
		dv->dv_base = (extbase + logical[i].first) * SECTOR_SIZE;
		dv->dv_size = logical[i].count * SECTOR_SIZE;
	}
  }
}

/*============================================================================*
 *				get_part_table				      *
 *============================================================================*/
static int get_part_table(
	struct blockdriver *bdp,
	int device,
	uint64_t offset,          	/* sector offset to the table */
	struct part_entry *table,	/* four entries */
	u8_t *tmp_buf)           	/* temporary buffer */
{
/* Read the partition table for the device, return true iff there were no
 * errors.
 */
  iovec_t iovec1;
  u64_t position;
  int r;
  struct device *dv;

  if ((dv = (*bdp->bdr_part)(device)) == NULL ||
      offset > UINT64_MAX / SECTOR_SIZE)
	return 0;
  position = offset * SECTOR_SIZE;
  if (position > dv->dv_size || CD_SECTOR_SIZE > dv->dv_size - position)
	return 0;
  iovec1.iov_addr = (vir_bytes) tmp_buf;
  iovec1.iov_size = CD_SECTOR_SIZE;
  r = (*bdp->bdr_transfer)(device, FALSE /*do_write*/, position, SELF,
	&iovec1, 1, BDEV_NOFLAGS);
  if (r != CD_SECTOR_SIZE) {
	return 0;
  }
  if (tmp_buf[510] != 0x55 || tmp_buf[511] != 0xAA) {
	/* Invalid partition table. */
	return 0;
  }
  memcpy(table, (tmp_buf + PART_TABLE_OFF), NR_PARTITIONS * sizeof(table[0]));
  return 1;
}

/*===========================================================================*
 *				sort					     *
 *===========================================================================*/
static void sort(struct part_entry *table)
{
/* Sort a partition table. */
  struct part_entry *pe, tmp;
  int n = NR_PARTITIONS;

  do {
	for (pe = table; pe < table + NR_PARTITIONS-1; pe++) {
		if (pe[0].sysind == NO_PART
			|| (pe[0].lowsec > pe[1].lowsec
					&& pe[1].sysind != NO_PART)) {
			tmp = pe[0]; pe[0] = pe[1]; pe[1] = tmp;
		}
	}
  } while (--n > 0);
}

