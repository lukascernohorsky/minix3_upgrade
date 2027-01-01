/*
 * Generic virtio library for MINIX 3
 *
 * Copyright (c) 2013, A. Welzel, <arne.welzel@gmail.com>
 *
 * This software is released under the BSD license. See the LICENSE file
 * included in the main directory of this source distribution for the
 * license terms and conditions.
 */

#define _SYSTEM 1

#include <assert.h>
#include <errno.h>				/* for OK... */
#include <string.h>				/* memset() */
#include <sys/mman.h>
#include <stdlib.h>				/* malloc() */

#include <machine/pci.h>			/* PCI_ILR, PCI_BAR... */
#include <machine/vmparam.h>			/* PAGE_SIZE */

#include <minix/syslib.h>			/* umap, vumap, alloc_..*/
#include <minix/vm.h>
#include <minix/sysutil.h>			/* panic(), at least */
#include <minix/virtio.h>			/* virtio system include */

#include "virtio_modern.h"
#include "virtio_ring.h"			/* virtio types / helper */

/*
 * About indirect descriptors:
 *
 * For each possible thread, a single indirect descriptor table is allocated.
 * If using direct descriptors would lead to the situation that another thread
 * might not be able to add another descriptor to the ring, indirect descriptors
 * are used.
 *
 * Indirect descriptors are pre-allocated. Each alloc_contig() call involves a
 * kernel call which is critical for performance.
 *
 * The size of indirect descriptor tables is chosen based on MAPVEC_NR. A driver
 * using this library should never add more than
 *
 *    MAPVEC_NR + MAPVEC_NR / 2
 *
 * descriptors to a queue as this represent the maximum size of an indirect
 * descriptor table.
 */

struct indirect_desc_table {
	int in_use;
	struct vring_desc *descs;
	phys_bytes paddr;
	size_t len;
};

struct virtio_queue {

	void *vaddr;				/* virtual addr of ring */
	phys_bytes paddr;			/* physical addr of ring */
	u32_t page;				/* physical guest page */

	u16_t num;				/* number of descriptors */
	u32_t ring_size;			/* size of ring in bytes */
	u32_t notify_offset;			/* modern notification BAR offset */
	struct vring vring;

	u16_t free_num;				/* free descriptors */
	u16_t free_head;			/* next free descriptor */
	u16_t free_tail;			/* last free descriptor */
	u16_t last_used;			/* we checked in used */

	void **data;				/* points to pointers */
};

struct virtio_device {

	const char *name;			/* for debugging */

	u16_t  port;				/* legacy io port */
	u32_t port_size;			/* legacy PCI I/O BAR size */
	u16_t subdevid;
	int devind;
	int modern;
	struct virtio_modern transport;
	void *bar_map[VIRTIO_PCI_BAR_COUNT];
	u32_t bar_size[VIRTIO_PCI_BAR_COUNT];
	u32_t negotiated;

	struct virtio_feature *features;	/* host / guest features */
	u8_t num_features;			/* max 32 */
	int indirect_supported;			/* negotiated, not merely offered */
	int irq_registered;

	struct virtio_queue *queues;		/* our queues */
	u16_t num_queues;

	int irq;				/* interrupt line */
	int irq_hook;				/* hook id */
	int msi;				/* is MSI enabled? */

	int threads;				/* max number of threads */

	struct indirect_desc_table *indirect;	/* indirect descriptor tables */
	int num_indirect;
};

static int is_matching_device(u16_t expected_sdid, u16_t vid, u16_t did,
	u16_t sdid);
#define PCI_CR_INTX_DISABLE 0x0400U
#define VIRTIO_MAX_BAR_SIZE (16U * 1024U * 1024U)

static void reset_transport(struct virtio_device *dev);
static void unmap_modern(struct virtio_device *dev);
static int init_modern_device(int devind, struct virtio_device *dev);
static int init_device(int devind, struct virtio_device *dev);
static int init_phys_queues(struct virtio_device *dev);
static int exchange_features(struct virtio_device *dev);
static int alloc_phys_queue(struct virtio_queue *q);
static void free_phys_queue(struct virtio_queue *q);
static void init_phys_queue(struct virtio_queue *q);
static int init_indirect_desc_table(struct indirect_desc_table *desc);
static int init_indirect_desc_tables(struct virtio_device *dev);
static void virtio_irq_register(struct virtio_device *dev);
static int virtio_irq_unregister(struct virtio_device *dev);
static void virtio_fail(struct virtio_device *dev, const char *reason) __attribute__((noreturn));
static int wants_kick(struct virtio_queue *q);
static void kick_queue(struct virtio_device *dev, int qidx);

struct virtio_device *
virtio_setup_device(u16_t subdevid, const char *name,
		struct virtio_feature *features, int num_features,
		int threads, int skip)
{
	int r, devind;
	u16_t vid, did, sdid;
	struct virtio_device *ret;

	/* bogus values? */
	if (skip < 0 || name == NULL || num_features < 0 || num_features > 32 ||
	    (num_features != 0 && features == NULL) || threads <= 0 ||
	    threads > 256)
		return NULL;
	for (int i = 0; i < num_features; i++)
		if (features[i].bit >= 32 || features[i].guest_support > 1)
			return NULL;

	pci_init();

	r = pci_first_dev(&devind, &vid, &did);

	while (r > 0) {
		sdid = pci_attr_r16(devind, PCI_SUBDID);
		if (is_matching_device(subdevid, vid, did, sdid) ||
		    (vid == VIRTIO_VENDOR_ID && subdevid < 0x40 &&
		    did == 0x1040 + subdevid)) {

			/* this is the device we are looking for */
			if (skip == 0)
				break;

			skip--;
		}

		r = pci_next_dev(&devind, &vid, &did);
	}

	/* pci_[first|next_dev()] return 0 if no device was found */
	if (r <= 0 || skip > 0)
		return NULL;

	/* allocate and set known info about the device */
	ret = malloc(sizeof(*ret));

	if (ret == NULL)
		return NULL;

	/* Prepare virtio_device intance */
	memset(ret, 0, sizeof(*ret));
	ret->name = name;
	ret->subdevid = subdevid;
	ret->devind = devind;
	ret->modern = (did == 0x1040 + subdevid);
	ret->features = features;
	ret->num_features = num_features;
	ret->threads = threads;
	/* see comment in the beginning of this file */
	ret->num_indirect = threads;

	if ((ret->modern ? init_modern_device(devind, ret) :
	    init_device(devind, ret)) != OK) {
		printf("%s: Could not initialize device\n", ret->name);
		goto err;
	}

	/* VirtIO status bits are cumulative, including on legacy devices. */
	if (!ret->modern) {
		virtio_write8(ret, VIRTIO_DEV_STATUS_OFF, VIRTIO_STATUS_ACK);
		virtio_write8(ret, VIRTIO_DEV_STATUS_OFF,
		    VIRTIO_STATUS_ACK | VIRTIO_STATUS_DRV);
	}

	if (exchange_features(ret) != OK) {
		printf("%s: Could not exchange features\n", ret->name);
		goto reset_err;
	}

	if (ret->indirect_supported && init_indirect_desc_tables(ret) != OK) {
		printf("%s: Could not initialize indirect tables\n", ret->name);
		goto reset_err;
	}

	if (!ret->indirect_supported)
		ret->num_indirect = 0;

	return ret;

/* Error path */
reset_err:
	reset_transport(ret);
err:
	if (ret->modern)
		unmap_modern(ret);
	free(ret);
	return NULL;
}

/* MMIO reads/writes are naturally aligned and sized. MINIX i386 is
 * little endian, as required by the modern register layout.
 */
static int
modern_mmio_read(void *ctx, unsigned bar, uint32_t off, unsigned width,
    uint32_t *value)
{
	struct virtio_device *dev = ctx;
	volatile uint8_t *p;
	if (bar >= VIRTIO_PCI_BAR_COUNT || dev->bar_map[bar] == NULL ||
	    off > dev->bar_size[bar] || width > dev->bar_size[bar] - off ||
	    (width != 1 && width != 2 && width != 4) || (off & (width - 1)))
		return EINVAL;
	p = (volatile uint8_t *)dev->bar_map[bar] + off;
	switch (width) {
	case 1: *value = *p; break;
	case 2: *value = *(volatile uint16_t *)p; break;
	case 4: *value = *(volatile uint32_t *)p; break;
	default: return EINVAL;
	}
	return OK;
}

static int
modern_mmio_write(void *ctx, unsigned bar, uint32_t off, unsigned width,
    uint32_t value)
{
	struct virtio_device *dev = ctx;
	volatile uint8_t *p;
	if (bar >= VIRTIO_PCI_BAR_COUNT || dev->bar_map[bar] == NULL ||
	    off > dev->bar_size[bar] || width > dev->bar_size[bar] - off ||
	    (width != 1 && width != 2 && width != 4) || (off & (width - 1)))
		return EINVAL;
	p = (volatile uint8_t *)dev->bar_map[bar] + off;
	switch (width) {
	case 1: *p = (uint8_t)value; break;
	case 2: *(volatile uint16_t *)p = (uint16_t)value; break;
	case 4: *(volatile uint32_t *)p = value; break;
	default: return EINVAL;
	}
	return OK;
}

static void
modern_delay(void *ctx, unsigned micros)
{
	(void)ctx;
	micro_delay(micros);
}

static void
unmap_modern(struct virtio_device *dev)
{
	for (unsigned i = 0; i < VIRTIO_PCI_BAR_COUNT; i++) {
		if (dev->bar_map[i] != NULL) {
			if (vm_unmap_phys(SELF, dev->bar_map[i], dev->bar_size[i]) != OK)
				panic("%s: cannot unmap VirtIO BAR", dev->name);
			dev->bar_map[i] = NULL;
			dev->bar_size[i] = 0;
		}
	}
}

/* Keep a single INTx path on both transports. Some firmware leaves MSI
 * or MSI-X enabled; the legacy device-specific offsets otherwise differ.
 */
static int
disable_pci_msi(int devind)
{
	uint8_t visited[64] = {0};
	unsigned pos, id, next;
	if (!(pci_attr_r16(devind, 0x06) & 0x10))
		return OK;
	for (pos = pci_attr_r8(devind, 0x34); pos; pos = next) {
		if (pos < 0x40 || pos > 0xfc || (pos & 3) || visited[pos / 4])
			return EINVAL;
		visited[pos / 4] = 1;
		id = pci_attr_r8(devind, pos);
		next = pci_attr_r8(devind, pos + 1);
		if (id == 0x05 || id == 0x11) {
			uint16_t ctrl = pci_attr_r16(devind, pos + 2);
			ctrl &= id == 0x05 ? ~1U : ~0x8000U;
			pci_attr_w16(devind, pos + 2, ctrl);
		}
	}
	return OK;
}

static int
init_modern_device(int devind, struct virtio_device *dev)
{
	uint8_t config[VIRTIO_PCI_CONFIG_BYTES];
	struct virtio_pci_bar bars[VIRTIO_PCI_BAR_COUNT];
	u32_t base[VIRTIO_PCI_BAR_COUNT], size;
	uint16_t command;
	int iof, r;
	struct virtio_pci_layout *layout = &dev->transport.layout;
	struct virtio_pci_region *regions[] = {
	    &layout->common, &layout->notify, &layout->isr, &layout->device };

	pci_reserve(devind);
	/* PCI service verifies BAR ownership and cannot expose memory above
	 * the 32-bit physical aperture. Never truncate such a BAR.
	 */
	command = pci_attr_r16(devind, PCI_CR);
	command = (command | PCI_CR_INTX_DISABLE | PCI_CR_MEM_EN) &
	    ~PCI_CR_MAST_EN;
	pci_attr_w16(devind, PCI_CR, command);
	for (unsigned i = 0; i < sizeof(config); i++)
		config[i] = pci_attr_r8(devind, i);
	memset(bars, 0, sizeof(bars));
	memset(base, 0, sizeof(base));
	for (unsigned i = 0; i < VIRTIO_PCI_BAR_COUNT; i++) {
		if (pci_get_bar(devind, PCI_BAR + i * 4, &base[i], &size, &iof) != OK)
			continue;
		if (iof || base[i] == 0 || size == 0 ||
		    (uint64_t)base[i] + size > UINT64_C(0x100000000))
			continue;
		bars[i].memory = 1;
		bars[i].size = size;
	}
	if ((r = virtio_pci_parse(config, bars, layout)) != OK) {
		printf("%s: invalid or inaccessible modern PCI capabilities (%d)\n",
		    dev->name, r);
		return r;
	}
	/* blk and net require device-specific config; e.g. RNG need not
	 * provide any, so keep the common transport reusable.
	 */
	if ((dev->subdevid == 1 || dev->subdevid == 2) &&
	    layout->device.length == 0)
		return EINVAL;
	if ((r = disable_pci_msi(devind)) != OK)
		return r;

	for (unsigned i = 0; i < sizeof(regions) / sizeof(regions[0]); i++) {
		unsigned bar = regions[i]->bar;
		if (!regions[i]->length || dev->bar_map[bar])
			continue;
		if (bars[bar].size > VIRTIO_MAX_BAR_SIZE)
			return EINVAL;
		dev->bar_map[bar] = vm_map_phys(SELF,
		    (void *)(uintptr_t)base[bar], (size_t)bars[bar].size);
		if (dev->bar_map[bar] == MAP_FAILED) {
			dev->bar_map[bar] = NULL;
			return ENOMEM;
		}
		dev->bar_size[bar] = (u32_t)bars[bar].size;
	}
	dev->transport.io.ctx = dev;
	dev->transport.io.read = modern_mmio_read;
	dev->transport.io.write = modern_mmio_write;
	dev->transport.io.delay = modern_delay;
	dev->irq = pci_attr_r8(devind, PCI_ILR);
	if (dev->irq == 0xff || dev->irq == 0)
		return EINVAL;
	reset_transport(dev);
	printf("%s: VirtIO 1.x modern PCI transport\n", dev->name);
	return OK;
}

static int
init_device(int devind, struct virtio_device *dev)
{
	u32_t base, size;
	int iof, r;

	pci_reserve(devind);

	if ((r = pci_get_bar(devind, PCI_BAR, &base, &size, &iof)) != OK) {
		printf("%s: Could not get BAR (%d)", dev->name, r);
		return r;
	}

	if (!iof) {
		printf("%s: PCI not IO space?", dev->name);
		return EINVAL;
	}

	if (base & 0xFFFF0000 || size < VIRTIO_DEV_SPECIFIC_OFF ||
	    size > 0x10000U - base) {
		printf("%s: IO port weird (%08x)", dev->name, base);
		return EINVAL;
	}

	/* Enable the legacy I/O BAR explicitly rather than depending on the
	 * boot firmware. Keep DMA/INTx disabled until queues are ready.
	 */
	u16_t command = pci_attr_r16(devind, PCI_CR);
	pci_attr_w16(devind, PCI_CR,
	    (command | PCI_CR_IO_EN | PCI_CR_INTX_DISABLE) & ~PCI_CR_MAST_EN);
	if ((r = disable_pci_msi(devind)) != OK)
		return r;
	dev->port = base;
	dev->port_size = size;

	/* Reset the device before beginning negotiation. */
	reset_transport(dev);

	/* Read IRQ line */
	dev->irq = pci_attr_r8(devind, PCI_ILR);

	return OK;
}

static int
exchange_features(struct virtio_device *dev)
{
	u32_t wanted = (u32_t)1 << VIRTIO_RING_F_INDIRECT_DESC;
	u32_t guest_features, host_features;
	struct virtio_feature *f;
	int r;

	for (int i = 0; i < dev->num_features; i++) {
		f = &dev->features[i];
		if (f->guest_support)
			wanted |= (u32_t)1 << f->bit;
	}
	/* Block bit 0 (BARRIER) is a legacy-only feature. */
	if (dev->modern && dev->subdevid == 2)
		wanted &= ~1U;

	if (dev->modern) {
		if ((r = virtio_modern_negotiate(&dev->transport, wanted,
		    &host_features, &guest_features)) != OK)
			return r;
	} else {
		host_features = virtio_read32(dev, VIRTIO_HOST_F_OFF);
		guest_features = host_features & wanted;
		virtio_write32(dev, VIRTIO_GUEST_F_OFF, guest_features);
	}
	for (int i = 0; i < dev->num_features; i++) {
		f = &dev->features[i];
		f->host_support = (host_features >> f->bit) & 1U;
	}
	dev->negotiated = guest_features;
	dev->indirect_supported =
	    (guest_features >> VIRTIO_RING_F_INDIRECT_DESC) & 1U;

	return OK;
}

int
virtio_alloc_queues(struct virtio_device *dev, int num_queues)
{
	int r = OK;

	assert(dev != NULL);

	/* Assume there's no device with more than 256 queues */
	if (num_queues <= 0 || num_queues > 256)
		return EINVAL;
	if (dev->queues != NULL)
		return EBUSY;

	/* allocate queue memory */
	dev->queues = malloc(num_queues * sizeof(dev->queues[0]));

	if (dev->queues == NULL)
		return ENOMEM;

	memset(dev->queues, 0, num_queues * sizeof(dev->queues[0]));
	dev->num_queues = num_queues;

	if ((r = init_phys_queues(dev)) != OK) {
		printf("%s: Could not initialize queues (%d)\n", dev->name, r);
		free(dev->queues);
		dev->queues = NULL;
		dev->num_queues = 0;
	}

	return r;
}

static int
init_phys_queues(struct virtio_device *dev)
{
	/* Initialize all queues */
	int i, j, r;
	struct virtio_queue *q;

	for (i = 0; i < dev->num_queues; i++) {
		q = &dev->queues[i];
		/* select the queue */
		if (dev->modern) {
			r = virtio_modern_queue_size(&dev->transport, i, &q->num);
			if (r != OK)
				goto free_phys_queues;
		} else {
			virtio_write16(dev, VIRTIO_QSEL_OFF, i);
			q->num = virtio_read16(dev, VIRTIO_QSIZE_OFF);
		}

		if (q->num == 0 || (q->num & (q->num - 1))) {
			printf("%s: Queue %d num=%d not ^2", dev->name, i,
							     q->num);
			r = EINVAL;
			goto free_phys_queues;
		}

		if ((r = alloc_phys_queue(q)) != OK)
			goto free_phys_queues;

		init_phys_queue(q);

		/* Let the host know about the guest physical page */
		if (dev->modern) {
			uint64_t p = q->paddr;
			uint64_t avail = p + ((char *)q->vring.avail - (char *)q->vaddr);
			uint64_t used = p + ((char *)q->vring.used - (char *)q->vaddr);
			r = virtio_modern_queue_setup(&dev->transport, i, q->num,
			    p, avail, used, &q->notify_offset);
			if (r != OK)
				goto free_phys_queues;
		} else {
			virtio_write32(dev, VIRTIO_QADDR_OFF, q->page);
		}
	}

	return OK;

/* Error path */
free_phys_queues:
	/* A queue already published to the device may still be DMA-visible.
	 * Reset before returning any published memory to VM.
	 */
	reset_transport(dev);
	for (j = 0; j < dev->num_queues; j++)
		if (dev->queues[j].vaddr != NULL)
			free_phys_queue(&dev->queues[j]);

	return r;
}

static int
alloc_phys_queue(struct virtio_queue *q)
{
	assert(q != NULL);

	/* How much memory do we need? */
	q->ring_size = vring_size(q->num, PAGE_SIZE);

	q->vaddr = alloc_contig(q->ring_size, AC_ALIGN4K, &q->paddr);

	if (q->vaddr == NULL)
		return ENOMEM;

	q->data = alloc_contig(sizeof(q->data[0]) * q->num, AC_ALIGN4K, NULL);

	if (q->data == NULL) {
		free_contig(q->vaddr, q->ring_size);
		q->vaddr = NULL;
		q->paddr = 0;
		return ENOMEM;
	}

	return OK;
}

void
virtio_device_ready(struct virtio_device *dev)
{
	assert(dev != NULL);

	/* Register IRQ line */
	virtio_irq_register(dev);

	/* Enable bus mastering and INTx only after configuring the rings. */
	uint16_t command = pci_attr_r16(dev->devind, PCI_CR);
	pci_attr_w16(dev->devind, PCI_CR,
	    (command | (dev->modern ? PCI_CR_MEM_EN : PCI_CR_IO_EN) |
	    PCI_CR_MAST_EN) & ~PCI_CR_INTX_DISABLE);
	if (dev->modern) {
		if (virtio_modern_ready(&dev->transport) != OK) {
			reset_transport(dev);
			panic("%s: modern VirtIO DRIVER_OK rejected", dev->name);
		}
	} else {
		virtio_write8(dev, VIRTIO_DEV_STATUS_OFF,
		    VIRTIO_STATUS_ACK | VIRTIO_STATUS_DRV | VIRTIO_STATUS_DRV_OK);
	}
}

void
virtio_free_queues(struct virtio_device *dev)
{
	int i;
	assert(dev != NULL);
	assert(dev->queues != NULL);
	assert(dev->num_queues > 0);

	/* Also safe on initialization failure before IRQ registration. */
	virtio_reset_device(dev);
	for (i = 0; i < dev->num_queues; i++)
		free_phys_queue(&dev->queues[i]);

	free(dev->queues);
	dev->num_queues = 0;
	dev->queues = NULL;
}

static void
free_phys_queue(struct virtio_queue *q)
{
	assert(q != NULL);
	assert(q->vaddr != NULL);

	free_contig(q->vaddr, q->ring_size);
	q->vaddr = NULL;
	q->paddr = 0;
	free_contig(q->data, sizeof(q->data[0]) * q->num);
	q->num = 0;
	q->data = NULL;
}

static void
init_phys_queue(struct virtio_queue *q)
{
	memset(q->vaddr, 0, q->ring_size);
	memset(q->data, 0, sizeof(q->data[0]) * q->num);

	/* physical page in guest */
	q->page = q->paddr / PAGE_SIZE;

	/* Set pointers in q->vring according to size */
	vring_init(&q->vring, q->num, q->vaddr, PAGE_SIZE);

	/* Everything's free at this point */
	for (int i = 0; i < q->num; i++) {
		q->vring.desc[i].flags = VRING_DESC_F_NEXT;
		q->vring.desc[i].next = (i + 1) & (q->num - 1);
	}

	q->free_num = q->num;
	q->free_head = 0;
	q->free_tail = q->num - 1;
	q->last_used = 0;

	return;
}

void
virtio_free_device(struct virtio_device *dev)
{
	int i;
	struct indirect_desc_table *desc;

	assert(dev != NULL);

	assert(dev->queues == NULL);
	/* A driver may have failed before marking the device ready. */
	virtio_reset_device(dev);

	for (i = 0; i < dev->num_indirect; i++) {
		desc = &dev->indirect[i];
		free_contig(desc->descs, desc->len);
	}

	dev->num_indirect = 0;

	free(dev->indirect);
	dev->indirect = NULL;
	if (dev->modern)
		unmap_modern(dev);

	free(dev);
}

static int
init_indirect_desc_table(struct indirect_desc_table *desc)
{
	desc->in_use = 0;
	desc->len = (MAPVEC_NR + MAPVEC_NR / 2) * sizeof(struct vring_desc);

	desc->descs = alloc_contig(desc->len, AC_ALIGN4K, &desc->paddr);
	if (desc->descs == NULL)
		return ENOMEM;
	memset(desc->descs, 0, desc->len);

	return OK;
}

static int
init_indirect_desc_tables(struct virtio_device *dev)
{
	int i, j, r;
	struct indirect_desc_table *desc;

	dev->indirect = malloc(dev->num_indirect * sizeof(dev->indirect[0]));

	if (dev->indirect == NULL) {
		printf("%s: Could not allocate indirect tables\n", dev->name);
		return ENOMEM;
	}

	memset(dev->indirect, 0, dev->num_indirect* sizeof(dev->indirect[0]));

	for (i = 0; i < dev->num_indirect; i++) {
		desc = &dev->indirect[i];
		if ((r = init_indirect_desc_table(desc)) != OK) {

			/* error path */
			for (j = 0; j < i; j++) {
				desc = &dev->indirect[j];
				free_contig(desc->descs, desc->len);
			}

			free(dev->indirect);
			dev->indirect = NULL;

			return r;
		}
	}

	return OK;
}

static void
clear_indirect_table(struct virtio_device *dev, struct vring_desc *vd)
{
	int i;
	struct indirect_desc_table *desc;

	if (!vd->len || !(vd->flags & VRING_DESC_F_INDIRECT))
		virtio_fail(dev, "invalid indirect descriptor state");
	for (i = 0; i < dev->num_indirect; i++) {
		desc = &dev->indirect[i];

		if (desc->paddr == vd->addr) {
			if (!desc->in_use || vd->len > desc->len)
				virtio_fail(dev, "invalid indirect descriptor ownership");
			desc->in_use = 0;
			vd->flags &= ~VRING_DESC_F_INDIRECT;
			vd->len = 0;
			return;
		}
	}
	virtio_fail(dev, "unknown indirect descriptor table");
}


inline static void
use_vring_desc(struct vring_desc *vd, struct vumap_phys *vp)
{
	vd->addr = vp->vp_addr & ~1UL;
	vd->len = vp->vp_size;
	vd->flags = VRING_DESC_F_NEXT;

	if (vp->vp_addr & 1)
		vd->flags |= VRING_DESC_F_WRITE;
}

static int
set_indirect_descriptors(struct virtio_device *dev, struct virtio_queue *q,
	struct vumap_phys *bufs, size_t num)
{
	/* Indirect descriptor tables are simply filled from left to right */
	int i;
	struct indirect_desc_table *desc;
	struct vring *vring = &q->vring;
	struct vring_desc *vd, *ivd = NULL;

	if (num == 0)
		return EINVAL;

	/* Find the first unused indirect descriptor table */
	for (i = 0; i < dev->num_indirect; i++) {
		desc = &dev->indirect[i];

		/* If an unused indirect descriptor table was found,
		 * mark it as being used and exit the loop.
		 */
		if (!desc->in_use) {
			desc->in_use = 1;
			break;
		}
	}

	/* Sanity check */
	if (i >= dev->num_indirect)
		return EAGAIN;

	/* For indirect descriptor tables, only a single descriptor from
	 * the main ring is used.
	 */
	vd = &vring->desc[q->free_head];
	vd->flags = VRING_DESC_F_INDIRECT;
	vd->addr = desc->paddr;
	vd->len = num * sizeof(desc->descs[0]);

	/* Initialize the descriptors in the indirect descriptor table */
	for (i = 0; i < (int)num; i++) {
		ivd = &desc->descs[i];

		use_vring_desc(ivd, &bufs[i]);
		ivd->next = i + 1;
	}

	/* Unset the next bit of the last descriptor */
	if (NULL != ivd)
		ivd->flags = ivd->flags & ~VRING_DESC_F_NEXT;

	/* Update queue, only a single descriptor was used */
	q->free_num -= 1;
	q->free_head = vd->next;
	return OK;
}

static void
set_direct_descriptors(struct virtio_device *dev, struct virtio_queue *q,
	struct vumap_phys *bufs, size_t num)
{
	u16_t i;
	size_t count;
	struct vring *vring = &q->vring;
	struct vring_desc *vd;

	if (0 == num)
		return;

	i = q->free_head;
	count = 0;
	do {
		/* The next free descriptor */
		if (i >= q->num)
			virtio_fail(dev, "invalid free descriptor index");
		vd = &vring->desc[i];

		/* The descriptor is linked in the free list, so
		 * it always has the next bit set.
		 */
		if (!(vd->flags & VRING_DESC_F_NEXT))
			virtio_fail(dev, "invalid free descriptor link");

		use_vring_desc(vd, &bufs[count]);
		i = vd->next;
	} while (++count < num);

	/* Unset the next bit of the last descriptor */
	vd->flags = vd->flags & ~VRING_DESC_F_NEXT;

	/* Update queue */
	q->free_num -= num;
	q->free_head = i;
}

int
virtio_to_queue(struct virtio_device *dev, int qidx, struct vumap_phys *bufs,
	size_t num, void *data)
{
	u16_t free_first;
	int left;
	struct virtio_queue *q;
	struct vring *vring;

	assert(dev != NULL && 0 <= qidx && qidx < dev->num_queues);
	q = &dev->queues[qidx];
	vring = &q->vring;

	if (!data || !bufs || num == 0 || num > MAPVEC_NR + MAPVEC_NR / 2)
		virtio_fail(dev, "invalid queue buffers");
	if (!q->num || q->free_num > q->num)
		virtio_fail(dev, "invalid queue descriptor count");
	for (size_t i = 0; i < num; i++) {
		if (!bufs[i].vp_size)
			virtio_fail(dev, "invalid queue buffer size");
#if SIZE_MAX > UINT32_MAX
		if (bufs[i].vp_size > UINT32_MAX)
			virtio_fail(dev, "queue buffer exceeds descriptor size");
#endif
	}
	if (!q->free_num)
		return EAGAIN;

	free_first = q->free_head;
	if (free_first >= q->num || q->data[free_first] != NULL)
		virtio_fail(dev, "invalid free descriptor head");

	left = (int)q->free_num - (int)num;

	if (!(left < dev->threads && dev->indirect_supported &&
	    set_indirect_descriptors(dev, q, bufs, num) == OK)) {
		/* If every indirect table is busy, direct descriptors are still
		 * usable. No descriptor or caller data is consumed on EAGAIN.
		 */
		if (num > q->free_num)
			return EAGAIN;
		set_direct_descriptors(dev, q, bufs, num);
	}

	/* Next index for host is old free_head */
	vring->avail->ring[vring->avail->idx % q->num] = free_first;

	/* Provided by the caller to identify this slot */
	q->data[free_first] = data;

	/* Make sure the host sees the new descriptors */
	__insn_barrier();

	/* advance last idx */
	vring->avail->idx += 1;

	/* Make sure the host sees the avail->idx */
	__insn_barrier();

	/* kick it! */
	kick_queue(dev, qidx);
	return 0;
}

int
virtio_from_queue(struct virtio_device *dev, int qidx, void **data,
	size_t *len)
{
	struct virtio_queue *q;
	struct vring *vring;
	struct vring_used_elem *uel;
	struct vring_desc *vd;
	int count = 0;
	u16_t idx;
	u16_t used_idx;
	u32_t id, length;

	assert(dev != NULL && 0 <= qidx && qidx < dev->num_queues);

	q = &dev->queues[qidx];
	vring = &q->vring;
	if (!q->num || q->free_num > q->num)
		virtio_fail(dev, "invalid queue descriptor count");

	/* Make sure we see changes done by the host */
	__insn_barrier();

	/* Keep the 16-bit monotonically wrapping index, not its modulo.
	 * Exactly one full ring of completions is not an empty queue.
	 */
	used_idx = vring->used->idx;
	if (q->last_used == used_idx)
		return -1;
	if ((u16_t)(used_idx - q->last_used) > q->num - q->free_num)
		virtio_fail(dev, "invalid completion count");

	uel = &vring->used->ring[q->last_used % q->num];
	id = uel->id;
	length = uel->len;
	if (id >= q->num || q->data[id] == NULL)
		virtio_fail(dev, "invalid completion ID");

	/* Validate the chain before changing the free list. Never follow a
	 * device-derived invalid index or loop forever on a corrupt chain.
	 */
	idx = (u16_t)id;
	for (;;) {
		vd = &vring->desc[idx];
		count++;
		if (count > q->num - q->free_num)
			virtio_fail(dev, "invalid descriptor chain");
		if (!(vd->flags & VRING_DESC_F_NEXT))
			break;
		if (vd->next >= q->num || (vd->flags & VRING_DESC_F_INDIRECT))
			virtio_fail(dev, "invalid descriptor link");
		idx = vd->next;
	}

	/* The free list can be empty, in which case its old tail is not
	 * owned by the driver. Rebuild the list from this completed chain.
	 */
	if (q->free_num) {
		if (q->free_tail >= q->num ||
		    !(vring->desc[q->free_tail].flags & VRING_DESC_F_NEXT))
			virtio_fail(dev, "invalid free descriptor tail");
		vring->desc[q->free_tail].next = (u16_t)id;
	} else {
		q->free_head = (u16_t)id;
	}
	if (vd->flags & VRING_DESC_F_INDIRECT)
		clear_indirect_table(dev, vd);
	q->free_tail = idx;
	vd->next = q->free_head;
	vd->flags = VRING_DESC_F_NEXT;
	q->free_num += count;
	q->last_used++;

	*data = q->data[id];
	q->data[id] = NULL;
	if (len != NULL)
		*len = length;

	return 0;
}

int
virtio_had_irq(struct virtio_device *dev)
{
	if (dev->modern) {
		uint8_t isr;
		if (virtio_modern_isr(&dev->transport, &isr) != OK)
			virtio_fail(dev, "modern ISR read failed");
		return isr & 1;
	}
	return virtio_read8(dev, VIRTIO_ISR_STATUS_OFF) & 1;
}

void
virtio_reset_device(struct virtio_device *dev)
{
	int r = OK;
	if (dev->irq_registered) {
		uint16_t command = pci_attr_r16(dev->devind, PCI_CR);
		pci_attr_w16(dev->devind, PCI_CR, command | PCI_CR_INTX_DISABLE);
		r = virtio_irq_unregister(dev);
	}
	/* An IRQ-policy error must not skip the DMA reset. */
	reset_transport(dev);
	if (r != OK)
		panic("%s: Unable to unregister IRQ %d", dev->name, r);
}

static void
virtio_fail(struct virtio_device *dev, const char *reason)
{
	/* A confirmed transport reset prevents further ordinary DMA before
	 * service recovery. Unconfirmed reset still needs VM/PCI fencing.
	 */
	virtio_reset_device(dev);
	panic("%s: %s", dev->name, reason);
}


void
virtio_irq_enable(struct virtio_device *dev)
{
	int r;
	if ((r = sys_irqenable(&dev->irq_hook)) != OK)
		virtio_fail(dev, "unable to enable IRQ");
}

void
virtio_irq_disable(struct virtio_device *dev)
{
	int r;
	if ((r = sys_irqdisable(&dev->irq_hook)) != OK)
		virtio_fail(dev, "unable to disable IRQ");
}

static int
wants_kick(struct virtio_queue *q)
{
	assert(q != NULL);
	return !(q->vring.used->flags & VRING_USED_F_NO_NOTIFY);
}

static void
kick_queue(struct virtio_device *dev, int qidx)
{
	assert(0 <= qidx && qidx < dev->num_queues);

	if (wants_kick(&dev->queues[qidx])) {
		if (dev->modern) {
			if (virtio_modern_notify(&dev->transport,
			    dev->queues[qidx].notify_offset, qidx) != OK)
				virtio_fail(dev, "modern queue notify failed");
		} else {
			virtio_write16(dev, VIRTIO_QNOTFIY_OFF, qidx);
		}
	}

	return;
}

static void
reset_transport(struct virtio_device *dev)
{
	if (dev->modern) {
		if (virtio_modern_reset(&dev->transport) != OK) {
			/* Stop bus mastering even if the device failed to reset;
			 * do not return published DMA memory as though it had.
			 */
			uint16_t failed = pci_attr_r16(dev->devind, PCI_CR);
			pci_attr_w16(dev->devind, PCI_CR,
			    (failed | PCI_CR_INTX_DISABLE) & ~PCI_CR_MAST_EN);
			panic("%s: modern VirtIO reset failed", dev->name);
		}
		uint16_t command = pci_attr_r16(dev->devind, PCI_CR);
		pci_attr_w16(dev->devind, PCI_CR,
		    (command | PCI_CR_INTX_DISABLE) & ~PCI_CR_MAST_EN);
		return;
	}
	virtio_write8(dev, VIRTIO_DEV_STATUS_OFF, 0);
	for (unsigned i = 0; i < 100; i++) {
		if (virtio_read8(dev, VIRTIO_DEV_STATUS_OFF) == 0) {
			uint16_t command = pci_attr_r16(dev->devind, PCI_CR);
			pci_attr_w16(dev->devind, PCI_CR,
			    (command | PCI_CR_INTX_DISABLE) & ~PCI_CR_MAST_EN);
			return;
		}
		micro_delay(10000);
	}
	uint16_t command = pci_attr_r16(dev->devind, PCI_CR);
	pci_attr_w16(dev->devind, PCI_CR,
	    (command | PCI_CR_INTX_DISABLE) & ~PCI_CR_MAST_EN);
	panic("%s: virtio device did not acknowledge reset", dev->name);
}

static int
is_matching_device(u16_t expected_sdid, u16_t vid, u16_t did, u16_t sdid)
{
	/* A modern-only PCI BAR is not a legacy port-I/O register window. */
	return vid == VIRTIO_VENDOR_ID && did >= 0x1000 && did <= 0x103f &&
	    sdid == expected_sdid;
}

static void
virtio_irq_register(struct virtio_device *dev)
{
	int r;
	if ((r = sys_irqsetpolicy(dev->irq, 0, &dev->irq_hook)) != OK)
		panic("%s: Unable to register IRQ %d", dev->name, r);
	dev->irq_registered = 1;
}

static int
virtio_irq_unregister(struct virtio_device *dev)
{
	int r = sys_irqrmpolicy(&dev->irq_hook);
	if (r == OK)
		dev->irq_registered = 0;
	return r;
}

static int
_supports(struct virtio_device *dev, int bit, int host)
{
	for (int i = 0; i < dev->num_features; i++) {
		struct virtio_feature *f = &dev->features[i];

		if (f->bit == bit)
			return host ? f->host_support : f->guest_support;
	}

	panic("%s: Feature not found bit=%d", dev->name, bit);
}

int
virtio_host_supports(struct virtio_device *dev, int bit)
{
	return _supports(dev, bit, 1);
}

int
virtio_guest_supports(struct virtio_device *dev, int bit)
{
	if (bit < 0 || bit >= 32)
		return 0;
	return (dev->negotiated >> bit) & 1U;
}


/* Just some wrappers around sys_read */
#define VIRTIO_READ_XX(xx, suff)					\
u##xx##_t								\
virtio_read##xx(struct virtio_device *dev, i32_t off)			\
{									\
	int r;								\
	u32_t ret;							\
	if ((r = sys_in##suff(dev->port + off, &ret)) != OK)		\
		panic("%s: Read failed %d %d r=%d", dev->name,		\
						    dev->port,		\
						    off,		\
						    r);			\
									\
	return ret;							\
}

VIRTIO_READ_XX(32, l)
VIRTIO_READ_XX(16, w)
VIRTIO_READ_XX(8, b)

/* Just some wrappers around sys_write */
#define VIRTIO_WRITE_XX(xx, suff)					\
void									\
virtio_write##xx(struct virtio_device *dev, i32_t off, u##xx##_t val)	\
{									\
	int r;								\
	if ((r = sys_out##suff(dev->port + off, val)) != OK)		\
		panic("%s: Write failed %d %d r=%d", dev->name,		\
						     dev->port,		\
						     off,		\
						     r);		\
}

VIRTIO_WRITE_XX(32, l)
VIRTIO_WRITE_XX(16, w)
VIRTIO_WRITE_XX(8, b)

/* Device-specific config accesses must stay within the reserved BAR.
 * Never compute an I/O port from a signed overflowing offset.
 */
static int
legacy_config_port(struct virtio_device *dev, i32_t offset,
    unsigned width, u32_t *port)
{
	u32_t start = VIRTIO_DEV_SPECIFIC_OFF;
	if (dev->msi)
		start += VIRTIO_MSI_ADD_OFF;
	if (offset < 0 || !width || start > dev->port_size ||
	    (u32_t)offset > dev->port_size - start ||
	    width > dev->port_size - start - (u32_t)offset)
		return EINVAL;
	*port = (u32_t)dev->port + start + (u32_t)offset;
	return OK;
}

#define VIRTIO_SREAD_XX(xx, suff)					\
u##xx##_t								\
virtio_sread##xx(struct virtio_device *dev, i32_t off)			\
{									\
	u32_t ret, port;							\
	if (dev->modern) {						\
		uint64_t value;						\
		if (off < 0 || virtio_modern_config_read(&dev->transport,	\
		    (uint32_t)off, xx / 8, &value) != OK)			\
			virtio_fail(dev, "modern config read failed");	\
		return (u##xx##_t)value;					\
	}								\
	if (legacy_config_port(dev, off, xx / 8, &port) != OK ||		\
	    sys_in##suff(port, &ret) != OK)					\
		virtio_fail(dev, "legacy config read failed");		\
	return ret;							\
}

VIRTIO_SREAD_XX(32, l)
VIRTIO_SREAD_XX(16, w)
VIRTIO_SREAD_XX(8, b)

#define VIRTIO_SWRITE_XX(xx, suff)					\
void									\
virtio_swrite##xx(struct virtio_device *dev, i32_t off, u##xx##_t val)	\
{									\
	u32_t port;							\
	if (dev->modern)						\
		virtio_fail(dev, "unsupported modern config write");	\
	if (legacy_config_port(dev, off, xx / 8, &port) != OK ||		\
	    sys_out##suff(port, val) != OK)					\
		virtio_fail(dev, "legacy config write failed");		\
}

VIRTIO_SWRITE_XX(32, l)
VIRTIO_SWRITE_XX(16, w)
VIRTIO_SWRITE_XX(8, b)

int
virtio_is_modern(struct virtio_device *dev)
{
	return dev->modern;
}

u64_t
virtio_sread64(struct virtio_device *dev, i32_t offset)
{
	uint64_t value;
	if (dev->modern) {
		if (offset < 0 || virtio_modern_config_read(&dev->transport,
		    (uint32_t)offset, 8, &value) != OK)
			virtio_fail(dev, "modern config read64 failed");
		return value;
	}
	u32_t port;
	if (legacy_config_port(dev, offset, 8, &port) != OK)
		virtio_fail(dev, "legacy config read64 out of range");
	/* Legacy devices have no generation register. Read twice and retry
	 * if capacity changed during the reads.
	 */
	for (unsigned i = 0; i < 100; i++) {
		u32_t high = virtio_sread32(dev, offset + 4);
		u32_t low = virtio_sread32(dev, offset);
		if (high == virtio_sread32(dev, offset + 4) &&
		    low == virtio_sread32(dev, offset))
			return ((u64_t)high << 32) | low;
	}
	virtio_fail(dev, "unstable legacy config read64");
}

int
virtio_input_config_query(struct virtio_device *dev, u8_t select, u8_t sub,
    u8_t *out, size_t len)
{
	if (dev == NULL || out == NULL)
		return EINVAL;
	if (!dev->modern || dev->subdevid != 18)
		return ENOTSUP;
	return virtio_modern_input_config_query(&dev->transport, select, sub,
	    out, len);
}

int
virtio_config_mac(struct virtio_device *dev, u8_t mac[6])
{
	if (dev->modern)
		return virtio_modern_config_mac(&dev->transport, mac);
	u32_t port, value;
	u8_t temp[6];
	int r;
	if ((r = legacy_config_port(dev, 0, sizeof(temp), &port)) != OK)
		return r;
	for (unsigned i = 0; i < sizeof(temp); i++) {
		if ((r = sys_inb(port + i, &value)) != OK)
			return r;
		temp[i] = (u8_t)value;
	}
	memcpy(mac, temp, sizeof(temp));
	return OK;
}
