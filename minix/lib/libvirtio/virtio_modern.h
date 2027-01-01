/*
 * Native VirtIO PCI 1.x MMIO transport. The mapping/PCI ownership is
 * supplied by libvirtio; this interface validates every register access.
 * MINIX BSD license. OASIS VirtIO 1.2, sections 2 and 4.1.
 */
#ifndef MINIX_LIBVIRTIO_MODERN_H
#define MINIX_LIBVIRTIO_MODERN_H

#include <stddef.h>
#include <stdint.h>
#include "virtio_pci.h"

struct virtio_modern_io {
	void *ctx;
	int (*read)(void *, unsigned, uint32_t, unsigned, uint32_t *);
	int (*write)(void *, unsigned, uint32_t, unsigned, uint32_t);
	void (*delay)(void *, unsigned);
};

struct virtio_modern {
	struct virtio_pci_layout layout;
	struct virtio_modern_io io;
};

int virtio_modern_status(struct virtio_modern *, uint8_t *);
int virtio_modern_reset(struct virtio_modern *);
int virtio_modern_negotiate(struct virtio_modern *, uint32_t, uint32_t *,
    uint32_t *);
int virtio_modern_ready(struct virtio_modern *);
int virtio_modern_queue_size(struct virtio_modern *, uint16_t, uint16_t *);
int virtio_modern_queue_setup(struct virtio_modern *, uint16_t, uint16_t,
    uint64_t, uint64_t, uint64_t, uint32_t *);
int virtio_modern_notify(struct virtio_modern *, uint32_t, uint16_t);
int virtio_modern_isr(struct virtio_modern *, uint8_t *);
int virtio_modern_config_read(struct virtio_modern *, uint32_t, unsigned,
    uint64_t *);
int virtio_modern_input_config_query(struct virtio_modern *, uint8_t, uint8_t,
    uint8_t *, size_t);
int virtio_modern_config_mac(struct virtio_modern *, uint8_t[6]);

#endif
