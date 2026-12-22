/*
 * Modern VirtIO PCI capability discovery, based on OASIS VirtIO 1.2,
 * section 4.1.4. The PCI transport code can use this parser before mapping
 * register windows. No register access or bus mastering occurs here.
 * Licensed under the MINIX BSD license.
 */
#include <errno.h>
#include <stddef.h>
#include <string.h>

#include "virtio_pci.h"

#define PCI_STATUS_CAPABILITIES 0x10
#define PCI_CAPABILITY_POINTER 0x34
#define PCI_HEADER_TYPE 0x0e
#define PCI_CAP_VENDOR 0x09
#define VIRTIO_CAP_COMMON 1
#define VIRTIO_CAP_NOTIFY 2
#define VIRTIO_CAP_ISR 3
#define VIRTIO_CAP_DEVICE 4

static uint32_t
read_le32(const uint8_t *p)
{
	return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
	    ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

int
virtio_pci_parse(const uint8_t config[VIRTIO_PCI_CONFIG_BYTES],
    const struct virtio_pci_bar bars[VIRTIO_PCI_BAR_COUNT],
    struct virtio_pci_layout *layout)
{
	struct virtio_pci_layout parsed;
	struct virtio_pci_region *region;
	uint8_t visited[VIRTIO_PCI_CONFIG_BYTES / 4];
	unsigned pos, next, cap_length, type, bar, alignment, minimum, did;
	uint32_t offset, length, multiplier;

	if (config == NULL || bars == NULL || layout == NULL)
		return EINVAL;
	memset(&parsed, 0, sizeof(parsed));
	memset(visited, 0, sizeof(visited));

	did = config[2] | ((unsigned)config[3] << 8);
	if (config[0] != 0xf4 || config[1] != 0x1a ||
	    did < 0x1000 || did > 0x107f ||
	    !(config[6] & PCI_STATUS_CAPABILITIES) ||
	    (config[PCI_HEADER_TYPE] & 0x7f) != 0)
		return ENODEV;

	for (pos = config[PCI_CAPABILITY_POINTER]; pos != 0; pos = next) {
		if (pos < 0x40 || pos > 0xfc || (pos & 3) || visited[pos / 4])
			return EINVAL;
		visited[pos / 4] = 1;
		next = config[pos + 1];
		if (config[pos] != PCI_CAP_VENDOR)
			continue;

		cap_length = config[pos + 2];
		type = config[pos + 3];
		if (cap_length < 4 || cap_length > VIRTIO_PCI_CONFIG_BYTES - pos)
			return EINVAL;

		/* Skip capability types not used by this transport. */
		switch (type) {
		case VIRTIO_CAP_COMMON:
			region = &parsed.common; minimum = 56; alignment = 4;
			break;
		case VIRTIO_CAP_NOTIFY:
			region = &parsed.notify; minimum = 2; alignment = 2;
			break;
		case VIRTIO_CAP_ISR:
			region = &parsed.isr; minimum = 1; alignment = 1;
			break;
		case VIRTIO_CAP_DEVICE:
			region = &parsed.device; minimum = 1; alignment = 1;
			break;
		default:
			continue;
		}

		if (cap_length < (type == VIRTIO_CAP_NOTIFY ? 20U : 16U))
			return EINVAL;
		bar = config[pos + 4];
		offset = read_le32(config + pos + 8);
		length = read_le32(config + pos + 12);
		if (bar >= VIRTIO_PCI_BAR_COUNT || !bars[bar].memory ||
		    length < minimum || (offset % alignment) ||
		    (uint64_t)offset + length > bars[bar].size ||
		    (uint64_t)offset + length > UINT64_C(0x100000000))
			return EINVAL;

		multiplier = 0;
		if (type == VIRTIO_CAP_NOTIFY) {
			multiplier = read_le32(config + pos + 16);
			if (multiplier && ((multiplier & 1) ||
			    (multiplier & (multiplier - 1))))
				return EINVAL;
		}

		/* The specification allows several capabilities of one type.
		 * Keep the first supported region, after validating all extents.
		 */
		if (region->length == 0) {
			region->bar = bar;
			region->offset = offset;
			region->length = length;
			if (type == VIRTIO_CAP_NOTIFY)
				parsed.notify_multiplier = multiplier;
		}
	}

	if (!parsed.common.length || !parsed.notify.length || !parsed.isr.length)
		return ENODEV;

	*layout = parsed;
	return 0;
}

int
virtio_pci_notify_offset(const struct virtio_pci_layout *layout,
    uint16_t queue_offset, uint32_t *bar_offset)
{
	uint64_t relative;

	if (layout == NULL || bar_offset == NULL ||
	    layout->notify.bar >= VIRTIO_PCI_BAR_COUNT ||
	    layout->notify.length < 2)
		return EINVAL;
	relative = (uint64_t)queue_offset * layout->notify_multiplier;
	if (relative > layout->notify.length - 2 ||
	    relative + layout->notify.offset > UINT32_MAX - 1U)
		return EINVAL;
	*bar_offset = (uint32_t)(relative + layout->notify.offset);
	return 0;
}
