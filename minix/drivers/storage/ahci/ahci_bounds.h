/* AHCI transfer arithmetic; independent of MMIO for regression testing. */
#ifndef MINIX_AHCI_BOUNDS_H
#define MINIX_AHCI_BOUNDS_H

#include <stdint.h>

static inline uint32_t
ahci_bit(unsigned n)
{
	return n < 32 ? UINT32_C(1) << n : 0;
}

static inline uint32_t
ahci_be32(const uint8_t bytes[4])
{
	return (uint32_t)bytes[0] << 24 | (uint32_t)bytes[1] << 16 |
	    (uint32_t)bytes[2] << 8 | (uint32_t)bytes[3];
}

static inline int
ahci_capacity_valid(uint64_t blocks, uint64_t sector, uint32_t minimum,
    uint32_t maximum)
{
	return blocks != 0 && sector != 0 && sector >= minimum && sector <= maximum &&
	    !(sector & 1) && blocks <= UINT64_MAX / sector;
}

/* Return the number of bytes discarded from the end of the final sector.
 * Use a nonnegative remainder even for non-power-of-two sector sizes.
 */
static inline uint32_t
ahci_trailing(uint32_t sector, uint32_t lead, uint32_t size)
{
	return (sector - ((uint64_t)lead + size) % sector) % sector;
}

static inline int
ahci_partition_valid(uint64_t capacity, uint64_t base, uint64_t size)
{
	return base <= capacity && size <= capacity - base;
}

/* An absent/unreadable register or a simultaneous error must not turn a
 * cleared command-issue bit into a false positive completion.
 */
static inline int
ahci_irq_success(uint32_t status, uint32_t enabled, uint32_t tfd,
    uint32_t fatal, uint32_t detach, uint32_t device_error)
{
	return status != UINT32_MAX && tfd != UINT32_MAX &&
	    !(status & fatal) && !(enabled & detach) && !(tfd & device_error);
}

/* i386 AHCI emits a zero upper physical-address dword. */
static inline int
ahci_dma_range(uint64_t base, uint64_t bytes, uint64_t maximum)
{
	return base != 0 && bytes != 0 && bytes <= maximum &&
	    base <= UINT32_MAX && bytes - 1 <= UINT32_MAX - base;
}

/* Match the already configured RS class rule (mass-storage/SATA/AHCI).
 * The revision byte does not affect the class or programming interface. */
static inline int
ahci_pci_class_valid(uint32_t class_revision)
{
    return (class_revision >> 8) == UINT32_C(0x010601);
}

/* DMA ring and temporary buffer alignment must hold in release builds. */
static inline int
ahci_dma_aligned(uint64_t base, uint64_t bytes, uint64_t maximum,
    uint32_t alignment)
{
    return alignment != 0 && !(base % alignment) &&
        ahci_dma_range(base, bytes, maximum);
}

static inline int
ahci_port_mask_valid(uint32_t mask, unsigned ports)
{
	return ports > 0 && ports <= 32 &&
	    (ports == 32 || (mask >> ports) == 0);
}

#endif
