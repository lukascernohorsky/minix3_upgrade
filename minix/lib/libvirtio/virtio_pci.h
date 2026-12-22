/*
 * Modern VirtIO PCI capability discovery, based on OASIS VirtIO 1.2,
 * section 4.1.4. No MMIO or DMA is performed by this parser.
 * This software is released under the BSD license of the MINIX source tree.
 */
#ifndef MINIX_LIBVIRTIO_PCI_H
#define MINIX_LIBVIRTIO_PCI_H

#include <stdint.h>

#define VIRTIO_PCI_CONFIG_BYTES 256
#define VIRTIO_PCI_BAR_COUNT 6

struct virtio_pci_bar {
	uint64_t size;
	int memory;
};

struct virtio_pci_region {
	uint32_t offset;
	uint32_t length;
	uint8_t bar;
};

struct virtio_pci_layout {
	struct virtio_pci_region common;
	struct virtio_pci_region notify;
	struct virtio_pci_region isr;
	struct virtio_pci_region device; /* length zero if absent */
	uint32_t notify_multiplier;
};

/* Parse a complete conventional PCI config image and discovered BAR sizes.
 * Returns zero only for a valid modern memory transport. A failed parse
 * publishes no partial layout. A caller must separately map/reserve BARs.
 */
int virtio_pci_parse(const uint8_t config[VIRTIO_PCI_CONFIG_BYTES],
    const struct virtio_pci_bar bars[VIRTIO_PCI_BAR_COUNT],
    struct virtio_pci_layout *layout);

/* Compute the byte offset in the notify BAR for a 16-bit queue notification
 * when VIRTIO_F_NOTIFICATION_DATA has not been negotiated.
 */
int virtio_pci_notify_offset(const struct virtio_pci_layout *layout,
    uint16_t queue_offset, uint32_t *bar_offset);

#endif
