/* VirtIO entropy device service. MINIX BSD license.
 * One writable descriptor, one outstanding request; never credit entropy
 * based on a device's claim. Only a confirmed completion is mixed.
 */
#include <minix/service.h>
#include <minix/virtio.h>
#include <minix/safecopies.h>
#include <stdint.h>

#include "virtio_rng_core.h"

#define RNG_DEVICE_ID 4
#define RNG_QUEUE 0
#define RNG_TIMEOUT_SECONDS 10U

static struct virtio_device *device;
static uint8_t *dma_buf;
static phys_bytes dma_phys;
static struct virtio_rng_core staging;
static uint64_t ticket;
static unsigned pending_ticks;
static int queues, pending, announced;

static void
rng_stop(void)
{
	/* Free queues resets the device and confirms quiescence. It does not
	 * return on unconfirmed reset. Never free the DMA buffer first. */
	if (device != NULL) {
		if (queues)
			virtio_free_queues(device);
		virtio_free_device(device);
		device = NULL;
	}
	queues = pending = 0;
	virtio_rng_core_stop(&staging);
	if (dma_buf != NULL) {
		explicit_memset(dma_buf, 0, VIRTIO_RNG_CHUNK_MAX);
		free_contig(dma_buf, VIRTIO_RNG_CHUNK_MAX);
		dma_buf = NULL;
	}
}

static int
rng_submit(void)
{
	struct vumap_phys buf;
	int r;

	if (pending)
		return EBUSY;
	r = virtio_rng_core_begin(&staging, VIRTIO_RNG_CHUNK_MAX, &ticket);
	if (r != OK)
		return EIO;

	memset(dma_buf, 0, VIRTIO_RNG_CHUNK_MAX);
	buf.vp_addr = dma_phys | 1; /* device-writable; aligned allocation */
	buf.vp_size = VIRTIO_RNG_CHUNK_MAX;
	r = virtio_to_queue(device, RNG_QUEUE, &buf, 1, &ticket);
	if (r != OK)
		return r; /* caller must stop/reset staging and transport */
	pending = 1;
	pending_ticks = 0;
	return OK;
}

static int
rng_mix(uint8_t *bytes, size_t count)
{
	endpoint_t ep;
	cp_grant_id_t grant;
	message m;
	int r;

	if (count == 0)
		return OK;
	if (count > RANDOM_VIRTIO_MAX)
		return EINVAL;
	if ((r = ds_retrieve_label_endpt("random", &ep)) != OK)
		return r;
	grant = cpf_grant_direct(ep, (vir_bytes)bytes, count, CPF_READ);
	if (!GRANT_VALID(grant))
		return ENOMEM;
	memset(&m, 0, sizeof(m));
	m.m_type = RANDOM_VIRTIO_MIX;
	m.m1_i1 = grant;
	m.m1_i2 = (int)count;
	/* The random service never calls this service synchronously. No
	 * DMA is outstanding while we wait for this grant to be consumed. */
	r = ipc_sendrec(ep, &m);
	cpf_revoke(grant);
	return r == OK ? m.m_type : r;
}

static int
rng_complete(void)
{
	void *cookie;
	size_t len, copied;
	uint8_t bytes[VIRTIO_RNG_CHUNK_MAX];
	int r;

	if (virtio_from_queue(device, RNG_QUEUE, &cookie, &len) != OK)
		return OK;
	if (!pending || cookie != &ticket || len > VIRTIO_RNG_CHUNK_MAX)
		return EIO;
	pending = 0;
	pending_ticks = 0;
	r = virtio_rng_core_complete(&staging, ticket, dma_buf, len);
	explicit_memset(dma_buf, 0, VIRTIO_RNG_CHUNK_MAX);
	if (r != OK)
		return EIO;
	if (len == 0)
		return OK;
	r = virtio_rng_core_take(&staging, bytes, sizeof(bytes), &copied);
	if (r != OK || copied != len) {
		explicit_memset(bytes, 0, sizeof(bytes));
		return EIO;
	}
	/* A missing/restarting random service is not a hardware error.
	 * Discard this batch instead of repeating it or crediting it. */
	r = rng_mix(bytes, copied);
	explicit_memset(bytes, 0, sizeof(bytes));
	if (r == OK && !announced) {
		printf("virtio_rng: delivered %u device bytes to random pool (zero credit)\n",
		    (unsigned)copied);
		announced = 1;
	}
	return OK;
}

static void
rng_alarm(void)
{
	int r;

	if (device == NULL)
		return;
	/* Poll as a fallback for a lost IRQ; limit submissions to one per
	 * alarm, including empty completions. A stalled request is reset. */
	r = rng_complete();
	if (r == OK && pending && ++pending_ticks >= RNG_TIMEOUT_SECONDS)
		r = ETIMEDOUT;
	if (r == OK && !pending)
		r = rng_submit();
	if (r == OK)
		r = sys_setalarm(sys_hz(), 0);
	if (r != OK) {
		printf("virtio_rng: stopped after error %d\n", r);
		rng_stop();
	}
}

static void
rng_intr(void)
{
	int r;

	if (device == NULL)
		return;
	if (virtio_had_irq(device)) {
		r = rng_complete();
		if (r != OK) {
			printf("virtio_rng: invalid completion (%d)\n", r);
			rng_stop();
			return;
		}
	}
	/* Shared/spurious INTx also needs reenabling. */
	virtio_irq_enable(device);
}

static int
rng_init(int UNUSED(type), sef_init_info_t *UNUSED(info))
{
	int r;

	virtio_rng_core_init(&staging);
	device = virtio_setup_device(RNG_DEVICE_ID, "virtio_rng", NULL, 0, 1, 0);
	if (device == NULL)
		return ENODEV;
	r = virtio_alloc_queues(device, 1);
	if (r != OK)
		goto fail;
	queues = 1;
	dma_buf = alloc_contig(VIRTIO_RNG_CHUNK_MAX, AC_ALIGN4K, &dma_phys);
	if (dma_buf == NULL) {
		r = ENOMEM;
		goto fail;
	}
	if (dma_phys & 1) {
		r = EINVAL;
		goto fail;
	}
	/* Arrange the watchdog before exposing a DMA request. */
	r = sys_setalarm(sys_hz(), 0);
	if (r != OK)
		goto fail;
	virtio_device_ready(device);
	virtio_irq_enable(device);
	r = rng_submit();
	if (r == OK) {
		printf("virtio_rng: ready (%s PCI)\n",
		    virtio_is_modern(device) ? "modern" : "legacy");
		return OK;
	}
fail:
	rng_stop();
	return r;
}

static void
rng_signal(int signo)
{
	if (signo == SIGTERM) {
		rng_stop();
		exit(0);
	}
}

int
main(void)
{
	message m;
	int status, r;

	sef_setcb_init_fresh(rng_init);
	sef_setcb_init_restart(rng_init);
	sef_setcb_signal_handler(rng_signal);
	sef_startup();
	for (;;) {
		r = sef_receive_status(ANY, &m, &status);
		if (r != OK)
			continue;
		if (!is_ipc_notify(status))
			continue;
		if (m.m_source == HARDWARE)
			rng_intr();
		else if (m.m_source == CLOCK)
			rng_alarm();
	}
}
