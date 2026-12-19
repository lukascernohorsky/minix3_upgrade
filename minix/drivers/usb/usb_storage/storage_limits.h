#ifndef MINIX_USB_STORAGE_LIMITS_H
#define MINIX_USB_STORAGE_LIMITS_H
#include <stdint.h>
#include <errno.h>

#define USB_STORAGE_SECTOR_SIZE 512U

/* READ CAPACITY(10) reports the last LBA, not the number of blocks.
 * 0xffffffff is the sentinel requiring READ CAPACITY(16), not a size. */
static inline int
usb_storage_capacity(uint32_t last, uint32_t block, uint64_t *size)
{
    if (block != USB_STORAGE_SECTOR_SIZE) return EINVAL;
    if (last == UINT32_MAX) return EOVERFLOW;
    *size = ((uint64_t)last + 1) * block;
    return 0;
}

/* Clamp to the partition, check absolute LBA before narrowing to the
 * SCSI READ/WRITE(10) wire format. No overflow or panic on media input. */
static inline int
usb_storage_window(uint64_t base, uint64_t size, uint64_t pos,
    unsigned long *bytes, uint32_t *lba)
{
    uint64_t start, sectors;
    if (pos >= size) { *bytes=0; return 0; }
    if (pos%USB_STORAGE_SECTOR_SIZE || base%USB_STORAGE_SECTOR_SIZE ||
        *bytes%USB_STORAGE_SECTOR_SIZE || !*bytes)
        return EINVAL;
    if (*bytes > size-pos)
        *bytes=(unsigned long)((size-pos) & ~(uint64_t)(USB_STORAGE_SECTOR_SIZE-1));
    if (!*bytes) return 0;
    if (base > UINT64_MAX-pos) return EOVERFLOW;
    start=(base+pos)/USB_STORAGE_SECTOR_SIZE;
    sectors=*bytes/USB_STORAGE_SECTOR_SIZE;
    if (start>UINT32_MAX || sectors-1>UINT32_MAX-start) return EOVERFLOW;
    *lba=(uint32_t)start;
    return 0;
}
#endif
