#ifndef MINIX_USB_STORAGE_MEDIA_BOUNDS_H
#define MINIX_USB_STORAGE_MEDIA_BOUNDS_H
#include "storage_limits.h"
/* Geometry visible through DIOCSETP is mutable. Check against the
 * independently retained READ CAPACITY size before using it. */
static inline int
usb_storage_media_extent(uint64_t capacity, uint64_t base, uint64_t size)
{
    if (!capacity || capacity > (uint64_t)UINT32_MAX * USB_STORAGE_SECTOR_SIZE ||
        capacity % USB_STORAGE_SECTOR_SIZE ||
        base % USB_STORAGE_SECTOR_SIZE || size % USB_STORAGE_SECTOR_SIZE ||
        base > capacity || size > capacity - base)
        return EINVAL;
    return 0;
}

/* Conventional synthetic CHS geometry (same 64x32 as blockdriver). */
static inline uint64_t
usb_storage_cylinders(uint64_t size)
{
    return size / (USB_STORAGE_SECTOR_SIZE * 64U * 32U);
}
#endif
