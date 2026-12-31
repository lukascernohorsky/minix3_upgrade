/* VirtIO single-port raw console service. MINIX BSD license.
 * No multiport/size/emergency-write features are negotiated.
 * The service owns DMA and uses libchardriver for grant-based I/O.
 */
#include <minix/service.h>
#include <minix/chardriver.h>
#include <minix/virtio.h>
#include "virtio_console_core.h"

enum { RXQ, TXQ, NQUEUES };
#define CHUNK VIRTIO_CONSOLE_CHUNK_MAX
#define CONSOLE_DEVICE 3
#define TX_TIMEOUT 10U

struct request {
	int active;
	endpoint_t endpt;
	cp_grant_id_t grant;
	cdev_id_t id;
	size_t size;
};

static struct virtio_device *device;
static struct virtio_console_core core;
static uint8_t *rx_dma, *tx_dma;
static phys_bytes rx_phys, tx_phys;
static uint64_t rx_ticket, tx_ticket;
static int queues, rx_pending, tx_pending, rx_deferred;
static unsigned tx_ticks, select_ops;
static endpoint_t select_endpt;
static struct request read_req, write_req;

static void
reply_request(struct request *req, int result)
{
	if (!req->active)
		return;
	req->active = 0;
	chardriver_reply_task(req->endpt, req->id, result);
}

static unsigned
ready_ops(void)
{
	if (device == NULL)
		return CDEV_OP_ERR | CDEV_OP_RD | CDEV_OP_WR;
	return (core.rx.used ? CDEV_OP_RD : 0) |
	    (core.tx.used < CHUNK && !write_req.active ? CDEV_OP_WR : 0);
}

static void
notify_select(void)
{
	unsigned ready = select_ops & ready_ops();
	if (ready) {
		select_ops &= ~ready;
		chardriver_reply_select(select_endpt, 0, ready);
	}
}

static void
console_stop(void)
{
	if (device != NULL) {
		if (queues)
			virtio_free_queues(device);
		virtio_free_device(device);
		device = NULL;
	}
	queues = rx_pending = tx_pending = rx_deferred = 0;
	virtio_console_core_stop(&core);
	if (rx_dma != NULL) {
		free_contig(rx_dma, CHUNK);
		rx_dma = NULL;
	}
	if (tx_dma != NULL) {
		free_contig(tx_dma, CHUNK);
		tx_dma = NULL;
	}
	reply_request(&read_req, EIO);
	reply_request(&write_req, EIO);
	notify_select();
}

static int
post_rx(void)
{
	struct vumap_phys buf;
	size_t n;
	int r;

	if (rx_pending || rx_deferred || !virtio_console_core_rx_room(&core))
		return OK;
	if (virtio_console_core_rx_prepare(&core, CHUNK, &n, &rx_ticket)
	    != OK || n == 0)
		return EIO;
	buf.vp_addr = rx_phys | 1;
	buf.vp_size = n;
	r = virtio_to_queue(device, RXQ, &buf, 1, &rx_ticket);
	if (r == OK)
		rx_pending = 1;
	return r;
}

static int
post_tx(void)
{
	struct vumap_phys buf;
	size_t n;
	int r;

	if (tx_pending || core.tx.used == 0)
		return OK;
	if (virtio_console_core_tx_prepare(&core, tx_dma, CHUNK, &n,
	    &tx_ticket) != OK || n == 0)
		return EIO;
	buf.vp_addr = tx_phys; /* host reads this descriptor */
	buf.vp_size = n;
	r = virtio_to_queue(device, TXQ, &buf, 1, &tx_ticket);
	if (r == OK) {
		tx_pending = 1;
		tx_ticks = 0;
	}
	return r;
}

/* Return only data successfully copied; don't consume on a grant error. */
static ssize_t
copy_rx(endpoint_t ep, cp_grant_id_t grant, size_t size)
{
	uint8_t consume[CHUNK];
	size_t n, got;
	int r;

	n = MIN(size, core.rx.used);
	if (n == 0)
		return size ? EAGAIN : 0;
	r = sys_safecopyto(ep, grant, 0, (vir_bytes)core.rx.bytes, n);
	if (r != OK)
		return r;
	if (virtio_console_core_read(&core, consume, n, &got) != OK ||
	    got != n) {
		console_stop();
		return EIO;
	}
	return (ssize_t)n;
}

/* As with a tty write, bytes accepted into the bounded output queue may
 * complete asynchronously; busy writers wait for capacity, not a spin. */
static ssize_t
copy_tx(endpoint_t ep, cp_grant_id_t grant, size_t size)
{
	uint8_t bytes[CHUNK];
	size_t n, got;
	int r;

	n = MIN(size, CHUNK - core.tx.used);
	if (!n)
		return size ? EAGAIN : 0;
	r = sys_safecopyfrom(ep, grant, 0, (vir_bytes)bytes, n);
	if (r != OK)
		return r;
	if (virtio_console_core_write(&core, bytes, n, &got) != OK ||
	    got != n || post_tx() != OK) {
		console_stop();
		return EIO;
	}
	return (ssize_t)n;
}

static int
service_queues(int poll)
{
	void *cookie;
	size_t len;

	if (poll)
		rx_deferred = 0;

	if (virtio_from_queue(device, RXQ, &cookie, &len) == OK) {
		if (!rx_pending || cookie != &rx_ticket ||
		    len > core.rx_reserved ||
		    virtio_console_core_rx_complete(&core, rx_ticket, rx_dma,
		    len) != OK)
			return EIO;
		rx_pending = 0;
		/* A zero-byte completion observed outside the periodic poll
		 * must not be reposted by another IRQ or a user read. */
		rx_deferred = !poll && len == 0;
	}
	if (virtio_from_queue(device, TXQ, &cookie, &len) == OK) {
		if (!tx_pending || cookie != &tx_ticket || len != 0 ||
		    virtio_console_core_tx_complete(&core, tx_ticket) != OK)
			return EIO;
		tx_pending = 0;
		tx_ticks = 0;
	}
	if (read_req.active && core.rx.used) {
		struct request req = read_req;
		read_req.active = 0;
		chardriver_reply_task(req.endpt, req.id,
		    copy_rx(req.endpt, req.grant, req.size));
		if (device == NULL)
			return EIO;
	}
	if (write_req.active && core.tx.used < CHUNK) {
		struct request req = write_req;
		write_req.active = 0;
		chardriver_reply_task(req.endpt, req.id,
		    copy_tx(req.endpt, req.grant, req.size));
		if (device == NULL)
			return EIO;
	}
	/* A zero-byte RX completion is not EOF. Avoid an interrupt storm
	 * by reposting only at the next alarm in that case. */
	if (post_rx() != OK)
		return EIO;
	if (post_tx() != OK)
		return EIO;
	notify_select();
	return OK;
}

static void
console_intr(unsigned int UNUSED(mask))
{
	if (device == NULL)
		return;
	if (virtio_had_irq(device) && service_queues(0) != OK) {
		console_stop();
		return;
	}
	virtio_irq_enable(device);
}

static void
console_alarm(clock_t UNUSED(stamp))
{
	if (device == NULL)
		return;
	if (service_queues(1) != OK ||
	    (tx_pending && ++tx_ticks >= TX_TIMEOUT) ||
	    sys_setalarm(sys_hz(), 0) != OK)
		console_stop();
	/* An idle RX request may legitimately remain owned indefinitely. */
}

static int
console_open(devminor_t minor, int UNUSED(access), endpoint_t UNUSED(ep))
{
	return minor != 0 ? ENXIO : device != NULL ? OK : EIO;
}

static ssize_t
console_read(devminor_t minor, u64_t UNUSED(pos), endpoint_t ep,
    cp_grant_id_t grant, size_t size, int flags, cdev_id_t id)
{
	ssize_t r;

	if (minor != 0 || device == NULL)
		return EIO;
	if (!size)
		return 0;
	if (read_req.active)
		return (flags & CDEV_NONBLOCK) ? EAGAIN : EBUSY;
	r = copy_rx(ep, grant, size);
	if (r == EAGAIN && !(flags & CDEV_NONBLOCK)) {
		read_req = (struct request){1, ep, grant, id, size};
		return EDONTREPLY;
	}
	if (device != NULL && post_rx() != OK)
		console_stop();
	return r;
}

static ssize_t
console_write(devminor_t minor, u64_t UNUSED(pos), endpoint_t ep,
    cp_grant_id_t grant, size_t size, int flags, cdev_id_t id)
{
	ssize_t r;

	if (minor != 0 || device == NULL)
		return EIO;
	if (!size)
		return 0;
	if (write_req.active)
		return (flags & CDEV_NONBLOCK) ? EAGAIN : EBUSY;
	r = copy_tx(ep, grant, size);
	if (r == EAGAIN && !(flags & CDEV_NONBLOCK)) {
		write_req = (struct request){1, ep, grant, id, size};
		return EDONTREPLY;
	}
	return r;
}

static int
console_cancel(devminor_t minor, endpoint_t ep, cdev_id_t id)
{
	if (minor != 0)
		return EINVAL;
	if (read_req.active && read_req.endpt == ep && read_req.id == id) {
		read_req.active = 0;
		return EINTR;
	}
	if (write_req.active && write_req.endpt == ep && write_req.id == id) {
		write_req.active = 0;
		notify_select();
		return EINTR;
	}
	return EDONTREPLY;
}

static int
console_select(devminor_t minor, unsigned int ops, endpoint_t ep)
{
	unsigned wanted, ready;

	if (minor != 0)
		return ENXIO;
	wanted = ops & (CDEV_OP_RD | CDEV_OP_WR | CDEV_OP_ERR);
	ready = wanted & ready_ops();
	if ((ops & CDEV_NOTIFY) && (wanted & ~ready)) {
		if (select_ops && select_endpt != ep)
			return EBUSY;
		select_endpt = ep;
		select_ops |= wanted & ~ready;
	}
	return ready;
}

static const struct chardriver table = {
	.cdr_open = console_open,
	.cdr_read = console_read,
	.cdr_write = console_write,
	.cdr_cancel = console_cancel,
	.cdr_select = console_select,
	.cdr_intr = console_intr,
	.cdr_alarm = console_alarm,
};

static int
console_init(int UNUSED(type), sef_init_info_t *UNUSED(info))
{
	int r;

	virtio_console_core_init(&core);
	device = virtio_setup_device(CONSOLE_DEVICE, "virtio_console",
	    NULL, 0, 1, 0);
	if (device == NULL)
		return ENODEV;
	r = virtio_alloc_queues(device, NQUEUES);
	if (r != OK)
		goto fail;
	queues = 1;
	rx_dma = alloc_contig(CHUNK, AC_ALIGN4K, &rx_phys);
	tx_dma = alloc_contig(CHUNK, AC_ALIGN4K, &tx_phys);
	if (!rx_dma || !tx_dma) {
		r = ENOMEM;
		goto fail;
	}
	if ((rx_phys | tx_phys) & 1) {
		r = EINVAL;
		goto fail;
	}
	if ((r = sys_setalarm(sys_hz(), 0)) != OK)
		goto fail;
	virtio_device_ready(device);
	virtio_irq_enable(device);
	if ((r = post_rx()) != OK)
		goto fail;
	chardriver_announce();
	printf("virtio_console: ready (%s PCI)\n",
	    virtio_is_modern(device) ? "modern" : "legacy");
	return OK;
fail:
	console_stop();
	return r;
}

static void
console_signal(int signo)
{
	if (signo == SIGTERM) {
		console_stop();
		chardriver_terminate();
	}
}

int
main(void)
{
	sef_setcb_init_fresh(console_init);
	sef_setcb_init_restart(console_init);
	sef_setcb_signal_handler(console_signal);
	sef_startup();
	chardriver_task(&table);
	return OK;
}
