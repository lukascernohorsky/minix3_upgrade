#ifndef AT_WINI_DMA_PRDT_H
#define AT_WINI_DMA_PRDT_H
#include <stdint.h>

#define PRDTE_FL_EOT 0x80U
struct prdte {
	uint32_t prdte_base;
	uint16_t prdte_count;
	uint8_t prdte_reserved;
	uint8_t prdte_flags;
};

/* Append exactly one validated physical span, splitting only at 64KiB
 * boundaries. Count 0 encodes exactly 64KiB, never an empty transfer. */
int ata_dma_append(struct prdte *, unsigned, unsigned *, uint64_t, uint64_t);
#endif
