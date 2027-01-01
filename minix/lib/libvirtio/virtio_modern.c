/* Native VirtIO PCI 1.x MMIO transport. MINIX BSD license. */
#include <errno.h>
#include <stddef.h>
#include <string.h>

#include "virtio_modern.h"
#include "virtio_input_core.h"

enum {
	DEVICE_FEATURE_SELECT = 0x00, DEVICE_FEATURE = 0x04,
	DRIVER_FEATURE_SELECT = 0x08, DRIVER_FEATURE = 0x0c,
	NUM_QUEUES = 0x12, DEVICE_STATUS = 0x14, CONFIG_GENERATION = 0x15,
	QUEUE_SELECT = 0x16, QUEUE_SIZE = 0x18, QUEUE_ENABLE = 0x1c,
	QUEUE_NOTIFY_OFF = 0x1e, QUEUE_DESC = 0x20, QUEUE_DRIVER = 0x28,
	QUEUE_DEVICE = 0x30
};
enum {
	STATUS_ACK = 1, STATUS_DRIVER = 2, STATUS_DRIVER_OK = 4,
	STATUS_FEATURES_OK = 8, STATUS_NEEDS_RESET = 64, STATUS_FAILED = 128
};
#define VERSION_1_HIGH_BIT UINT32_C(1)
#define POLL_LIMIT 100
#define POLL_US 10000

static int
access_ok(const struct virtio_pci_region *r, uint32_t off, unsigned width)
{
	return r->bar < VIRTIO_PCI_BAR_COUNT &&
	    (width == 1 || width == 2 || width == 4) &&
	    off <= r->length && width <= r->length - off &&
	    (uint64_t)r->offset + off + width <= UINT64_C(0x100000000) &&
	    !((r->offset + off) & (width - 1));
}

static int
rd(struct virtio_modern *t, const struct virtio_pci_region *r,
    uint32_t off, unsigned width, uint32_t *value)
{
	if (!access_ok(r, off, width))
		return EINVAL;
	return t->io.read(t->io.ctx, r->bar, r->offset + off, width, value);
}

static int
wr(struct virtio_modern *t, const struct virtio_pci_region *r,
    uint32_t off, unsigned width, uint32_t value)
{
	if (!access_ok(r, off, width))
		return EINVAL;
	return t->io.write(t->io.ctx, r->bar, r->offset + off, width, value);
}

#define CR(t, o, w, v) rd((t), &(t)->layout.common, (o), (w), (v))
#define CW(t, o, w, v) wr((t), &(t)->layout.common, (o), (w), (v))

static int
write64(struct virtio_modern *t, uint32_t off, uint64_t value)
{
	int r;
	if ((r = CW(t, off, 4, (uint32_t)value)) != 0)
		return r;
	return CW(t, off + 4, 4, (uint32_t)(value >> 32));
}

int
virtio_modern_status(struct virtio_modern *t, uint8_t *status)
{
	uint32_t value;
	int r = CR(t, DEVICE_STATUS, 1, &value);
	if (r == 0)
		*status = (uint8_t)value;
	return r;
}

int
virtio_modern_reset(struct virtio_modern *t)
{
	uint8_t status;
	int r;
	if ((r = CW(t, DEVICE_STATUS, 1, 0)) != 0)
		return r;
	for (unsigned i = 0; i < POLL_LIMIT; i++) {
		if ((r = virtio_modern_status(t, &status)) != 0)
			return r;
		if (status == 0)
			return 0;
		t->io.delay(t->io.ctx, POLL_US);
	}
	return ETIMEDOUT;
}

int
virtio_modern_negotiate(struct virtio_modern *t, uint32_t wanted,
    uint32_t *offered, uint32_t *selected)
{
	uint32_t low, high;
	uint8_t status;
	int r;
	if ((r = virtio_modern_status(t, &status)) != 0)
		return r;
	if (status != 0)
		return EBUSY;
	if ((r = CW(t, DEVICE_STATUS, 1, STATUS_ACK)) != 0 ||
	    (r = CW(t, DEVICE_STATUS, 1, STATUS_ACK | STATUS_DRIVER)) != 0 ||
	    (r = CW(t, DEVICE_FEATURE_SELECT, 4, 0)) != 0 ||
	    (r = CR(t, DEVICE_FEATURE, 4, &low)) != 0 ||
	    (r = CW(t, DEVICE_FEATURE_SELECT, 4, 1)) != 0 ||
	    (r = CR(t, DEVICE_FEATURE, 4, &high)) != 0)
		return r;
	if (!(high & VERSION_1_HIGH_BIT))
		return ENOTSUP;

	/* No packed ring, ACCESS_PLATFORM, notification-data, etc. until
	 * the driver implements them. A device can reject this combination.
	 */
	uint32_t accepted = low & wanted;
	if ((r = CW(t, DRIVER_FEATURE_SELECT, 4, 0)) != 0 ||
	    (r = CW(t, DRIVER_FEATURE, 4, accepted)) != 0 ||
	    (r = CW(t, DRIVER_FEATURE_SELECT, 4, 1)) != 0 ||
	    (r = CW(t, DRIVER_FEATURE, 4, VERSION_1_HIGH_BIT)) != 0 ||
	    (r = CW(t, DEVICE_STATUS, 1,
	        STATUS_ACK | STATUS_DRIVER | STATUS_FEATURES_OK)) != 0 ||
	    (r = virtio_modern_status(t, &status)) != 0)
		return r;
	if ((status & (STATUS_FEATURES_OK | STATUS_NEEDS_RESET |
	    STATUS_FAILED)) != STATUS_FEATURES_OK)
		return ENOTSUP;
	*offered = low;
	*selected = accepted;
	return 0;
}

int
virtio_modern_ready(struct virtio_modern *t)
{
	uint8_t status;
	int r;
	if ((r = virtio_modern_status(t, &status)) != 0)
		return r;
	if (status != (STATUS_ACK | STATUS_DRIVER | STATUS_FEATURES_OK))
		return EINVAL;
	if ((r = CW(t, DEVICE_STATUS, 1, status | STATUS_DRIVER_OK)) != 0 ||
	    (r = virtio_modern_status(t, &status)) != 0)
		return r;
	return status == (STATUS_ACK | STATUS_DRIVER | STATUS_FEATURES_OK |
	    STATUS_DRIVER_OK) ? 0 : EIO;
}

int
virtio_modern_queue_size(struct virtio_modern *t, uint16_t queue,
    uint16_t *size)
{
	uint32_t available, enabled, maximum, notify;
	uint8_t status;
	int r;
	uint32_t ignored;
	if ((r = virtio_modern_status(t, &status)) != 0)
		return r;
	if (status != (STATUS_ACK | STATUS_DRIVER | STATUS_FEATURES_OK))
		return EINVAL;
	if ((r = CR(t, NUM_QUEUES, 2, &available)) != 0)
		return r;
	if (queue >= available)
		return ENODEV;
	if ((r = CW(t, QUEUE_SELECT, 2, queue)) != 0 ||
	    (r = CR(t, QUEUE_ENABLE, 2, &enabled)) != 0 ||
	    (r = CR(t, QUEUE_SIZE, 2, &maximum)) != 0 ||
	    (r = CR(t, QUEUE_NOTIFY_OFF, 2, &notify)) != 0)
		return r;
	if (enabled || maximum == 0 || maximum > 32768 ||
	    (maximum & (maximum - 1)) || notify > UINT16_MAX)
		return EINVAL;
	if ((r = virtio_pci_notify_offset(&t->layout, (uint16_t)notify,
	    &ignored)) != 0)
		return r;
	*size = (uint16_t)maximum;
	return 0;
}

int
virtio_modern_queue_setup(struct virtio_modern *t, uint16_t queue,
    uint16_t size, uint64_t desc, uint64_t driver, uint64_t device,
    uint32_t *notify_offset)
{
	uint16_t maximum;
	uint32_t notify, offset, enabled;
	int r;
	if (!size || (size & (size - 1)) || !desc || !driver || !device ||
	    (desc & 15) || (driver & 1) || (device & 3))
		return EINVAL;
	if ((r = virtio_modern_queue_size(t, queue, &maximum)) != 0)
		return r;
	if (size > maximum)
		return EINVAL;
	if ((r = CR(t, QUEUE_NOTIFY_OFF, 2, &notify)) != 0 ||
	    (r = virtio_pci_notify_offset(&t->layout, (uint16_t)notify,
	        &offset)) != 0)
		return r;
	if ((r = CW(t, QUEUE_SIZE, 2, size)) != 0 ||
	    (r = write64(t, QUEUE_DESC, desc)) != 0 ||
	    (r = write64(t, QUEUE_DRIVER, driver)) != 0 ||
	    (r = write64(t, QUEUE_DEVICE, device)) != 0 ||
	    (r = CW(t, QUEUE_ENABLE, 2, 1)) != 0 ||
	    (r = CR(t, QUEUE_ENABLE, 2, &enabled)) != 0)
		return r;
	if (enabled != 1)
		return EIO;
	*notify_offset = offset;
	return 0;
}

int
virtio_modern_notify(struct virtio_modern *t, uint32_t offset, uint16_t queue)
{
	if (offset < t->layout.notify.offset)
		return EINVAL;
	return wr(t, &t->layout.notify, offset - t->layout.notify.offset, 2,
	    queue);
}

int
virtio_modern_isr(struct virtio_modern *t, uint8_t *isr)
{
	uint32_t value;
	int r = rd(t, &t->layout.isr, 0, 1, &value);
	if (r == 0)
		*isr = (uint8_t)value;
	return r;
}

int
virtio_modern_config_read(struct virtio_modern *t, uint32_t off,
    unsigned width, uint64_t *value)
{
	uint32_t before, after, low, high;
	int r;
	if (width != 1 && width != 2 && width != 4 && width != 8)
		return EINVAL;
	if (off > t->layout.device.length || width > t->layout.device.length - off)
		return EINVAL;
	for (unsigned i = 0; i < POLL_LIMIT; i++) {
		high = 0;
		if ((r = CR(t, CONFIG_GENERATION, 1, &before)) != 0 ||
		    (r = rd(t, &t->layout.device, off,
		        width == 8 ? 4 : width, &low)) != 0)
			return r;
		if (width == 8 &&
		    (r = rd(t, &t->layout.device, off + 4, 4, &high)) != 0)
			return r;
		if ((r = CR(t, CONFIG_GENERATION, 1, &after)) != 0)
			return r;
		if (before == after) {
			*value = ((uint64_t)high << 32) | low;
			return 0;
		}
	}
	return EAGAIN;
}

int
virtio_modern_config_mac(struct virtio_modern *t, uint8_t mac[6])
{
	uint8_t temp[6];
	uint32_t before, after, value;
	int r;
	for (unsigned n = 0; n < POLL_LIMIT; n++) {
		if ((r = CR(t, CONFIG_GENERATION, 1, &before)) != 0)
			return r;
		for (unsigned i = 0; i < 6; i++) {
			if ((r = rd(t, &t->layout.device, i, 1, &value)) != 0)
				return r;
			temp[i] = (uint8_t)value;
		}
		if ((r = CR(t, CONFIG_GENERATION, 1, &after)) != 0)
			return r;
		if (before == after) {
			for (unsigned i = 0; i < 6; i++)
				mac[i] = temp[i];
			return 0;
		}
	}
	return EAGAIN;
}


/* Input selection is the only device-specific write this interface allows.
 * Read only the fields defined by the selected payload, not reserved bytes. */
static int
input_snapshot(struct virtio_modern *t, uint8_t select, uint8_t sub,
    uint8_t p[VIRTIO_INPUT_CONFIG_BYTES])
{
	const struct virtio_pci_region *reg = &t->layout.device;
	uint32_t value;
	unsigned width, size;
	int r;

	memset(p, 0, VIRTIO_INPUT_CONFIG_BYTES);
	for (unsigned i = 0; i < 3; i++) {
		if ((r = rd(t, reg, i, 1, &value)) != 0)
			return r;
		p[i] = (uint8_t)value;
	}
	size = p[2];
	/* A device may report an unsupported selection as an all-zero
	 * configuration. Only an empty response may omit the selector echo. */
	if (p[0] == 0 && p[1] == 0 && size == 0) {
		p[0] = select;
		p[1] = sub;
	} else if (p[0] != select || p[1] != sub)
		return EIO;
	/* PCI may advertise less than the maximum 128-byte payload. Check
	 * the entire reported extent before reading any payload bytes. */
	if (size > VIRTIO_INPUT_PAYLOAD_MAX || reg->length < 8 ||
	    size > reg->length - 8)
		return EINVAL;
	width = select == VIRTIO_INPUT_ABS_SELECT ? 4 : 1;
	if (width == 4 && size != 0 && size != 20)
		return EINVAL;
	for (unsigned i = 0; i < size; i += width) {
		if ((r = rd(t, reg, 8 + i, width, &value)) != 0)
			return r;
		for (unsigned j = 0; j < width; j++)
			p[8 + i + j] = (uint8_t)(value >> (8 * j));
	}
	return 0;
}

/* Device initialization only, before DRIVER_OK. No arbitrary register
 * offset or payload write; a failed query never publishes a snapshot. */
int
virtio_modern_input_config_query(struct virtio_modern *t, uint8_t select,
    uint8_t sub, uint8_t *out, size_t len)
{
	const uint8_t init_status = STATUS_ACK | STATUS_DRIVER | STATUS_FEATURES_OK;
	uint8_t first[VIRTIO_INPUT_CONFIG_BYTES], second[VIRTIO_INPUT_CONFIG_BYTES];
	uint8_t status;
	uint32_t before, after;
	int r;

	if (t == NULL || out == NULL || len != sizeof(first))
		return EINVAL;
	if (!((select == VIRTIO_INPUT_BITS_SELECT &&
	    (sub == 1 || sub == 2 || sub == 3 || sub == 17)) ||
	    (select == VIRTIO_INPUT_ABS_SELECT && sub <= 1)))
		return EINVAL;
	/* The fixed header is eight bytes; absent ABS data needs no payload
	 * access. The caller still receives a full zero-padded snapshot. */
	if (!access_ok(&t->layout.device, 0, 1) ||
	    !access_ok(&t->layout.device, 7, 1))
		return EINVAL;
	if ((r = virtio_modern_status(t, &status)) != 0)
		return r;
	if (status != init_status)
		return EINVAL;
	if ((r = wr(t, &t->layout.device, 0, 1, select)) != 0 ||
	    (r = wr(t, &t->layout.device, 1, 1, sub)) != 0)
		return r;
	for (unsigned n = 0; n < POLL_LIMIT; n++) {
		if ((r = CR(t, CONFIG_GENERATION, 1, &before)) != 0)
			return r;
		if ((r = input_snapshot(t, select, sub, first)) != 0 ||
		    (r = input_snapshot(t, select, sub, second)) != 0 ||
		    (r = CR(t, CONFIG_GENERATION, 1, &after)) != 0)
			return r;
		if (before != after || memcmp(first, second, sizeof(first)))
			continue;
		if ((r = virtio_modern_status(t, &status)) != 0)
			return r;
		if (status != init_status)
			return EIO;
		memcpy(out, first, sizeof(first));
		return 0;
	}
	return EAGAIN;
}
