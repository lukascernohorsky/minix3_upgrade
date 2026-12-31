/* VirtIO-SCSI direct-access disk service. MINIX BSD license.
 * First profile: one target (LUN 0) per PCI controller instance, no hotplug,
 * task management, bidirectional commands or multiqueue negotiation.
 */
#include <minix/service.h>
#include <minix/blockdriver.h>
#include <minix/drvlib.h>
#include <minix/virtio.h>
#include <sys/ioc_disk.h>
#include "virtio_scsi_core.h"

#define SCSI_DEVICE 8
#define REQUEST_QUEUE 2
#define NQUEUES 3
#define CDB_SIZE 32U
#define SENSE_SIZE 96U
#define REQ_SIZE (8U + 8U + 3U + CDB_SIZE)
#define RESP_HEADER 12U
#define RESP_SIZE (RESP_HEADER + SENSE_SIZE)
#define BOUNCE_SIZE (32U * 1024U)
#define WAIT_POLLS 5000U

static struct virtio_device *device;
static uint8_t *request, *response, *bounce;
static phys_bytes request_phys, response_phys, bounce_phys;
static int queues, open_count, dirty, terminating;
static unsigned target, max_bytes;
static uint64_t tag;
static struct virtio_scsi_disk_capacity capacity;
static struct device parts[DEV_PER_DRIVE], subparts[SUB_PER_DRIVE];
static struct blockdriver table;

static uint32_t
le32(const uint8_t *p)
{
	return (uint32_t)p[0] | (uint32_t)p[1]<<8 |
	    (uint32_t)p[2]<<16 | (uint32_t)p[3]<<24;
}

static void
be32_store(uint8_t *p, uint32_t v)
{
	for (unsigned i = 0; i < 4; i++)
		p[i] = (uint8_t)(v >> (24 - 8*i));
}

static void
be64_store(uint8_t *p, uint64_t v)
{
	for (unsigned i = 0; i < 8; i++)
		p[i] = (uint8_t)(v >> (56 - 8*i));
}

static void
scsi_stop(void)
{
	if (device != NULL) {
		if (queues)
			virtio_free_queues(device);
		virtio_free_device(device);
		device = NULL;
	}
	queues = 0;
	if (request != NULL) {
		free_contig(request, REQ_SIZE);
		request = NULL;
	}
	if (response != NULL) {
		free_contig(response, RESP_SIZE);
		response = NULL;
	}
	if (bounce != NULL) {
		explicit_memset(bounce, 0, BOUNCE_SIZE);
		free_contig(bounce, BOUNCE_SIZE);
		bounce = NULL;
	}
}

/* Serial service: one in-flight request. Request/response have distinct,
 * aligned physical buffers even though their protocol sizes are odd.
 * All device-writable descriptors follow device-readable descriptors.
 */
static int
scsi_command(const uint8_t *cdb, size_t cdb_len, size_t bytes, int write)
{
	struct vumap_phys v[3];
	size_t n = 0, used, actual, max_used;
	void *cookie;
	int r;

	if (device == NULL)
		return EIO;
	if (!cdb_len || cdb_len > CDB_SIZE || bytes > max_bytes ||
	    bytes > BOUNCE_SIZE || target > UINT8_MAX)
		return EINVAL;
	if (tag == UINT64_MAX) {
		scsi_stop();
		return EOVERFLOW;
	}
	memset(request, 0, REQ_SIZE);
	memset(response, 0xff, RESP_SIZE);
	if (!write && bytes)
		memset(bounce, 0, bytes);
	request[0] = 1; /* single-level LUN addressing, LUN zero */
	request[1] = (uint8_t)target;
	++tag;
	for (unsigned i = 0; i < 8; i++)
		request[8+i] = (uint8_t)(tag >> (8*i)); /* LE/native x86 */
	memcpy(request + 19, cdb, cdb_len);
	v[n++] = (struct vumap_phys){request_phys, REQ_SIZE};
	if (write && bytes)
		v[n++] = (struct vumap_phys){bounce_phys, bytes};
	v[n++] = (struct vumap_phys){response_phys | 1, RESP_SIZE};
	if (!write && bytes)
		v[n++] = (struct vumap_phys){bounce_phys | 1, bytes};
	r = virtio_to_queue(device, REQUEST_QUEUE, v, n, &tag);
	if (r != OK) {
		printf("virtio_scsi: enqueue opcode=%02x bytes=%lu error=%d\n",
		    (unsigned)cdb[0], (unsigned long)bytes, r);
		return r;
	}

	for (unsigned i = 0; i < WAIT_POLLS; i++) {
		if (virtio_from_queue(device, REQUEST_QUEUE, &cookie, &used) == OK)
			goto completed;
		micro_delay(1000);
	}
	/* Do not release any potentially DMA-visible memory on timeout
	 * until the established transport has reset and acknowledged it. */
	printf("virtio_scsi: timeout opcode=%02x bytes=%lu\n",
	    (unsigned)cdb[0], (unsigned long)bytes);
	scsi_stop();
	return ETIMEDOUT;

completed:
	(void)virtio_had_irq(device);
	virtio_irq_enable(device);
	/* QEMU virtio-scsi reports the response size plus the submitted
	 * scatter/gather length in both directions. For data-out accept only
	 * that exact alternate total, and count just the response as written.
	 * The outgoing buffer is never treated as device-written data. All
	 * response, residual, cookie and read-coverage checks still apply. */
	if (write && bytes != 0 && used == RESP_SIZE + bytes)
		used = RESP_SIZE;
	max_used = RESP_SIZE + (write ? 0 : bytes);
	if (cookie != &tag || used < RESP_HEADER || used > max_used ||
	    le32(response) > SENSE_SIZE ||
	    le32(response) > used - RESP_HEADER || le32(response+4) > bytes) {
		printf("virtio_scsi: completion opcode=%02x dir=%s bytes=%lu used=%lu max=%lu cookie-ok=%d sense=%lu resid=%lu\n",
		    (unsigned)cdb[0], write ? "out" : "in", (unsigned long)bytes,
		    (unsigned long)used, (unsigned long)max_used, cookie == &tag,
		    (unsigned long)le32(response), (unsigned long)le32(response+4));
		scsi_stop();
		return EIO;
	}
	/* A transport error/status, short transfer or sense result must
	 * not be reported as a successful read/write. Never retry writes. */
	if (response[11] != 0 || response[10] != 0) {
		printf("virtio_scsi: status opcode=%02x response=%u status=%u resid=%lu\n",
		    (unsigned)cdb[0], (unsigned)response[11],
		    (unsigned)response[10], (unsigned long)le32(response+4));
		return response[11] == 3 ? ENXIO : EIO;
	}
	actual = bytes - le32(response+4);
	if (actual != bytes) {
		printf("virtio_scsi: short opcode=%02x bytes=%lu actual=%lu\n",
		    (unsigned)cdb[0], (unsigned long)bytes, (unsigned long)actual);
		return EIO;
	}
	if (!write && actual > used - RESP_HEADER - le32(response)) {
		printf("virtio_scsi: read coverage opcode=%02x used=%lu actual=%lu\n",
		    (unsigned)cdb[0], (unsigned long)used, (unsigned long)actual);
		scsi_stop();
		return EIO;
	}
	return OK;
}

static int
probe_disk(void)
{
	uint8_t cdb[CDB_SIZE] = {0};
	struct virtio_scsi_disk_identity identity;
	int r;

	/* Standard INQUIRY: only non-removable direct-access disks. */
	cdb[0] = 0x12;
	cdb[4] = VIRTIO_SCSI_INQUIRY_BYTES;
	r = scsi_command(cdb, 6, VIRTIO_SCSI_INQUIRY_BYTES, 0);
	if (r != OK)
		return r;
	if (virtio_scsi_inquiry_decode(bounce, VIRTIO_SCSI_INQUIRY_BYTES,
	    &identity) != OK || identity.removable)
		return ENODEV;

	memset(cdb, 0, sizeof(cdb));
	/* UNIT ATTENTION at initial power-on may require a second TUR. */
	r = scsi_command(cdb, 6, 0, 0);
	if (r == EIO && device != NULL)
		r = scsi_command(cdb, 6, 0, 0);
	if (r != OK)
		return r;

	cdb[0] = 0x25; /* READ CAPACITY(10) */
	r = scsi_command(cdb, 10, VIRTIO_SCSI_CAPACITY10_BYTES, 0);
	if (r != OK)
		return r;
	if (bounce[0] == 0xff && bounce[1] == 0xff &&
	    bounce[2] == 0xff && bounce[3] == 0xff) {
		memset(cdb, 0, sizeof(cdb));
		cdb[0] = 0x9e;
		cdb[1] = 0x10; /* READ CAPACITY(16) service action */
		be32_store(cdb + 10, VIRTIO_SCSI_CAPACITY16_BYTES);
		r = scsi_command(cdb, 16, VIRTIO_SCSI_CAPACITY16_BYTES, 0);
		if (r != OK)
			return r;
		r = virtio_scsi_capacity16_decode(bounce,
		    VIRTIO_SCSI_CAPACITY16_BYTES, &capacity);
	} else {
		r = virtio_scsi_capacity10_decode(bounce,
		    VIRTIO_SCSI_CAPACITY10_BYTES, &capacity);
	}
	if (r != OK || !capacity.bytes ||
	    (capacity.logical_block_size != 512 &&
	     capacity.logical_block_size != 4096) ||
	    max_bytes < capacity.logical_block_size)
		return ENOTSUP;
	return OK;
}

static struct device *
scsi_part(devminor_t minor)
{
	if (minor < DEV_PER_DRIVE)
		return &parts[minor];
	if (minor >= MINOR_d0p0s0 &&
	    minor - MINOR_d0p0s0 < SUB_PER_DRIVE)
		return &subparts[minor - MINOR_d0p0s0];
	return NULL;
}

static int
scsi_open(devminor_t minor, int UNUSED(access))
{
	struct device *dv = scsi_part(minor);

	if (!device || terminating)
		return EIO;
	if (!dv)
		return ENXIO;
	if (open_count == 0) {
		memset(parts, 0, sizeof(parts));
		memset(subparts, 0, sizeof(subparts));
		parts[0].dv_size = capacity.bytes;
		/* Existing MINIX partition helper uses 512-byte sectors.
		 * Expose 4Kn disks as whole devices, not guessed partitions. */
		if (capacity.logical_block_size == 512)
			partition(&table, 0, P_PRIMARY, 0);
	}
	if (!device)
		return EIO;
	if (!dv->dv_size)
		return ENXIO;
	if (open_count == INT_MAX)
		return EBUSY;
	open_count++;
	return OK;
}

static int
scsi_flush(void)
{
	uint8_t cdb[10] = {0x35}; /* SYNCHRONIZE CACHE(10), all blocks */
	int r = scsi_command(cdb, sizeof(cdb), 0, 0);
	if (r == OK)
		dirty = 0;
	return r;
}

static int
scsi_close(devminor_t minor)
{
	int r = OK;
	if (!scsi_part(minor) || open_count <= 0)
		return EINVAL;
	if (--open_count == 0 && dirty)
		r = scsi_flush();
	if (open_count == 0 && terminating) {
		scsi_stop();
		blockdriver_terminate();
	}
	return r;
}

static int
copy_grant(endpoint_t ep, const iovec_t *v, size_t off, size_t len,
    int write)
{
	if (ep == SELF) {
		/* The partition helper passes a full-width local address. */
		void *buf = (void *)(v->iov_addr + off);
		if (write)
			memcpy(bounce, buf, len);
		else
			memcpy(buf, bounce, len);
		return OK;
	}
	return write ? sys_safecopyfrom(ep, (cp_grant_id_t)v->iov_addr, off,
	    (vir_bytes)bounce, len) : sys_safecopyto(ep, (cp_grant_id_t)v->iov_addr, off,
	    (vir_bytes)bounce, len);
}

static ssize_t
scsi_transfer(devminor_t minor, int write, u64_t pos, endpoint_t ep,
    iovec_t *iov, unsigned int count, int flags)
{
	struct device *dv = scsi_part(minor);
	iovec_t *v = iov;
	size_t total = 0, done = 0, block, chunk_limit;
	int r = OK;

	if (!device)
		return EIO;
	if (!dv || !dv->dv_size)
		return ENXIO;
	block = capacity.logical_block_size;
	if (count > NR_IOREQS || (flags & ~BDEV_FORCEWRITE) || !block || pos % block ||
	    dv->dv_base % block || dv->dv_size % block ||
	    dv->dv_base > capacity.bytes ||
	    dv->dv_size > capacity.bytes - dv->dv_base)
		return EINVAL;
	for (unsigned i = 0; i < count; i++) {
		if (v[i].iov_size % block || v[i].iov_size > LONG_MAX - total ||
		    (ep != SELF && v[i].iov_addr > INT_MAX) ||
		    (ep == SELF && v[i].iov_size > UINTPTR_MAX - v[i].iov_addr))
			return EINVAL;
		total += v[i].iov_size;
	}
	if (pos >= dv->dv_size)
		return 0;
	if (total > dv->dv_size - pos)
		total = (size_t)(dv->dv_size - pos);
	pos += dv->dv_base;
	chunk_limit = max_bytes - max_bytes % block;

	for (unsigned i = 0; i < count && done < total; i++) {
		size_t off = 0;
		while (off < v[i].iov_size && done < total) {
			uint8_t cdb[16] = {0};
			size_t n = MIN(MIN(v[i].iov_size - off, total - done),
			    chunk_limit);
			cdb[0] = write ? 0x8a : 0x88; /* WRITE/READ(16) */
			if (write && (flags & BDEV_FORCEWRITE))
				cdb[1] = 0x08; /* FUA: force unit access */
			be64_store(cdb + 2, pos / block);
			be32_store(cdb + 10, (uint32_t)(n / block));
			if (write && (r = copy_grant(ep, &v[i], off, n, 1)) != OK) {
				printf("virtio_scsi: copy-out bytes=%lu error=%d\n", (unsigned long)n, r);
				goto out;
			}
			/* Even a failed write may have modified media. */
			if (write)
				dirty = 1;
			r = scsi_command(cdb, sizeof(cdb), n, write);
			if (r != OK)
				goto out;
			if (!write && (r = copy_grant(ep, &v[i], off, n, 0)) != OK) {
				printf("virtio_scsi: copy-in bytes=%lu error=%d\n", (unsigned long)n, r);
				goto out;
			}
			pos += n;
			off += n;
			done += n;
		}
	}
out:
	return done ? (ssize_t)done : r;
}

static int
scsi_ioctl(devminor_t minor, unsigned long req, endpoint_t ep,
    cp_grant_id_t grant, endpoint_t UNUSED(user_ep))
{
	if (!scsi_part(minor))
		return ENXIO;
	switch (req) {
	case DIOCFLUSH:
		return scsi_flush();
	case DIOCOPENCT:
		return sys_safecopyto(ep, grant, 0, (vir_bytes)&open_count,
		    sizeof(open_count));
	default:
		return ENOTTY;
	}
}

static void
scsi_intr(unsigned int UNUSED(mask))
{
	if (device != NULL) {
		(void)virtio_had_irq(device);
		virtio_irq_enable(device);
	}
}

static struct blockdriver table = {
	.bdr_type = BLOCKDRIVER_TYPE_DISK,
	.bdr_open = scsi_open,
	.bdr_close = scsi_close,
	.bdr_transfer = scsi_transfer,
	.bdr_ioctl = scsi_ioctl,
	.bdr_part = scsi_part,
	.bdr_intr = scsi_intr,
};

static int
scsi_init(int type, sef_init_info_t *UNUSED(info))
{
	long instance = 0, selected = 0;
	uint32_t sectors;
	int r;

	env_parse("instance", "d", 0, &instance, 0, 255);
	env_parse("target", "d", 0, &selected, 0, 255);
	target = (unsigned)selected;
	device = virtio_setup_device(SCSI_DEVICE, "virtio_scsi", NULL, 0,
	    1, (int)instance);
	if (!device)
		return ENODEV;
	/* VirtIO-SCSI config sizes and limits are device-defined. Use the
	 * mandatory default header sizes; no config writes or feature claims. */
	sectors = virtio_sread32(device, 8);
	if (!virtio_sread32(device, 0) || !virtio_sread32(device, 4) ||
	    !sectors || virtio_sread32(device, 20) != SENSE_SIZE ||
	    virtio_sread32(device, 24) != CDB_SIZE ||
	    target > virtio_sread16(device, 30)) {
		r = ENOTSUP;
		goto fail;
	}
	max_bytes = sectors < BOUNCE_SIZE/512 ? sectors*512 : BOUNCE_SIZE;
	if ((r = virtio_alloc_queues(device, NQUEUES)) != OK)
		goto fail;
	queues = 1;
	request = alloc_contig(REQ_SIZE, AC_ALIGN4K, &request_phys);
	response = alloc_contig(RESP_SIZE, AC_ALIGN4K, &response_phys);
	bounce = alloc_contig(BOUNCE_SIZE, AC_ALIGN4K, &bounce_phys);
	if (!request || !response || !bounce) {
		r = ENOMEM;
		goto fail;
	}
	if ((request_phys | response_phys | bounce_phys) & 1) {
		r = EINVAL;
		goto fail;
	}
	virtio_device_ready(device);
	virtio_irq_enable(device);
	if ((r = probe_disk()) != OK)
		goto fail;
	parts[0].dv_size = capacity.bytes;
	blockdriver_announce(type);
	printf("virtio_scsi: target %u LUN 0, %llu bytes, %u-byte blocks (%s PCI)\n",
	    target, (unsigned long long)capacity.bytes,
	    capacity.logical_block_size, virtio_is_modern(device) ? "modern" : "legacy");
	return OK;
fail:
	scsi_stop();
	return r;
}

static void
scsi_signal(int signo)
{
	if (signo != SIGTERM)
		return;
	terminating = 1;
	if (open_count == 0) {
		scsi_stop();
		blockdriver_terminate();
	}
}

int
main(int argc, char **argv)
{
	env_setargs(argc, argv);
	sef_setcb_init_fresh(scsi_init);
	sef_setcb_init_restart(scsi_init);
	sef_setcb_signal_handler(scsi_signal);
	sef_startup();
	blockdriver_task(&table);
	return OK;
}
