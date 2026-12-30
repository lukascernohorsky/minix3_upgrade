/*
 * Functional fixture for the actual i386 virtio-blk driver entry points.
 * Only ordinary in-memory read/write/flush requests; no hardware or DMA.
 * The freestanding runner is linked by test_virtio_blk_transfer.sh.
 */
#define main virtio_blk_service_main
#include "../minix/drivers/storage/virtio_blk/virtio_blk.c"
#undef main

static unsigned char disk[8 * VIRTIO_BLK_BLOCK_SIZE];
static unsigned char data[2 * VIRTIO_BLK_BLOCK_SIZE] __attribute__((aligned(2)));
static struct virtio_blk_outhdr headers[VIRTIO_BLK_NUM_THREADS];
static u16_t statuses[VIRTIO_BLK_NUM_THREADS];
static unsigned requests, maps, sleeps, flushes;
static int last_access;
static int map_mode; /* 0 contiguous, 1 split, 2 capacity-limited prefix */
static int flush_supported = 1, flush_submit_error, flush_status = VIRTIO_BLK_S_OK;
static unsigned worker_changes, last_workers, terminations;

static void finish(int code) __attribute__((noreturn));
static void finish(int code)
{
#if defined(VIRTIO_BLK_HOST_FIXTURE)
	_Exit(code);
#else
	__asm__ volatile ("int $0x80" : : "a"(1), "b"(code) : "memory");
	for (;;) {}
#endif
}
#define CHECK(c, code) do { if (!(c)) finish(code); } while (0)

void *memset(void *dst, int value, size_t n)
{
	unsigned char *p = dst;
	for (size_t i = 0; i < n; i++) p[i] = value;
	return dst;
}

int printf(const char *fmt, ...)
{
	(void)fmt;
	return 0;
}

void panic(const char *fmt, ...)
{
	(void)fmt;
	finish(90);
}

thread_id_t blockdriver_mt_get_tid(void) { return 0; }
void blockdriver_mt_sleep(void) { sleeps++; }
void blockdriver_mt_set_workers(device_id_t device,unsigned int workers)
{ CHECK(device == 0, 40); worker_changes++; last_workers = workers; }
void blockdriver_mt_terminate(void) { terminations++; }
int virtio_guest_supports(struct virtio_device *dev, int bit)
{
	(void)dev;
	return (bit == VIRTIO_BLK_F_FLUSH && flush_supported) || bit == VIRTIO_BLK_F_BARRIER;
}

int sys_vumap(endpoint_t proc, struct vumap_vir *v, int n, size_t offset,
	int access, struct vumap_phys *p, int *capacity)
{
	CHECK(proc == SELF && offset == 0 && n > 0 && n <= *capacity, 10);
	last_access = access;
	maps++;
    if (map_mode == 1) {
        CHECK(n == 1 && v[0].vv_size == 1024 && *capacity >= 2, 51);
        p[0].vp_addr = v[0].vv_addr; p[0].vp_size = 512;
        p[1].vp_addr = v[0].vv_addr + 512; p[1].vp_size = 512;
        *capacity = 2;
        return OK;
    }
    if (map_mode == 2) {
        CHECK(n == 2 && v[0].vv_size == 512, 52);
        p[0].vp_addr = v[0].vv_addr; p[0].vp_size = 512;
        *capacity = 1;
        return OK;
    }
	for (int i = 0; i < n; i++) {
		p[i].vp_addr = v[i].vv_addr;
		p[i].vp_size = v[i].vv_size;
	}
	*capacity = n;
	return OK;
}

int virtio_to_queue(struct virtio_device *dev, int qidx,
	struct vumap_phys *p, size_t n, void *cookie)
{
	(void)dev;
	struct virtio_blk_outhdr *h = (void *)(vir_bytes)p[0].vp_addr;
	unsigned char *status = (void *)(vir_bytes)(p[n - 1].vp_addr & ~(phys_bytes)1);
	CHECK(qidx == 0 && *(thread_id_t *)cookie == 0 && h == headers, 11);
	CHECK(p[0].vp_size == sizeof(*h) && p[n - 1].vp_size == 1, 12);
	requests++;
	if (h->type == VIRTIO_BLK_T_FLUSH) {
		CHECK(n == 2, 13);
		flushes++;
        if (flush_submit_error) return flush_submit_error;
        *status = flush_status;
        return OK;
	} else {
		size_t pos = h->sector * VIRTIO_BLK_BLOCK_SIZE;
		CHECK(h->type == VIRTIO_BLK_T_IN || h->type == VIRTIO_BLK_T_OUT, 14);
		for (size_t i = 1; i + 1 < n; i++) {
            CHECK((p[i].vp_addr & 1) == (h->type == VIRTIO_BLK_T_IN), 53);
			unsigned char *buf = (void *)(vir_bytes)(p[i].vp_addr & ~(phys_bytes)1);
			CHECK(pos + p[i].vp_size <= sizeof(disk), 15);
			for (size_t j = 0; j < p[i].vp_size; j++) {
				if (h->type == VIRTIO_BLK_T_OUT) disk[pos++] = buf[j];
				else buf[j] = disk[pos++];
			}
		}
	}
	*status = VIRTIO_BLK_S_OK;
	return OK;
}

#ifdef VIRTIO_BLK_HOST_FIXTURE
void fixture_entry(void)
#else
void _start(void)
#endif
{
	iovec_s_t v[2];
	hdrs_vir = headers;
	hdrs_phys = (phys_bytes)(vir_bytes)headers;
	status_vir = statuses;
	status_phys = (phys_bytes)(vir_bytes)statuses;
	blk_config.capacity = 8;
	part[0].dv_size = sizeof(disk);
	part[1].dv_base = 2 * VIRTIO_BLK_BLOCK_SIZE;
	part[1].dv_size = 3 * VIRTIO_BLK_BLOCK_SIZE;
	for (unsigned i = 0; i < sizeof(data); i++) data[i] = (unsigned char)(i + 19);
	v[0].iov_grant = (cp_grant_id_t)(vir_bytes)data;
	v[0].iov_size = VIRTIO_BLK_BLOCK_SIZE;
	v[1].iov_grant = (cp_grant_id_t)(vir_bytes)(data + VIRTIO_BLK_BLOCK_SIZE);
	v[1].iov_size = VIRTIO_BLK_BLOCK_SIZE;

	CHECK(virtio_blk_transfer(1, 1, 0, SELF, (iovec_t *)v, 2, 0) == 1024, 20);
	CHECK(last_access == VUA_READ && requests == 1 && sleeps == 1, 21);
	for (unsigned i = 0; i < 1024; i++) CHECK(disk[1024+i] == (unsigned char)(i+19), 22);
	memset(data, 0, sizeof(data));
	CHECK(virtio_blk_transfer(1, 0, 0, SELF, (iovec_t *)v, 2, 0) == 1024, 23);
	CHECK(last_access == VUA_WRITE && requests == 2 && sleeps == 2, 24);
	for (unsigned i = 0; i < 1024; i++) CHECK(data[i] == (unsigned char)(i+19), 25);

	/* Normal final-sector read, spanning the partition end. */
	memset(disk + 2048, 0x5a, 512);
	memset(data, 0x33, sizeof(data));
	CHECK(virtio_blk_transfer(1, 0, 1024, SELF, (iovec_t *)v, 2, 0) == 512, 26);
	for (unsigned i = 0; i < 512; i++) CHECK(data[i] == 0x5a && data[512+i] == 0x33, 27);
	CHECK(virtio_blk_transfer(1, 0, 1024, SELF, (iovec_t *)v, 1, 0) == 512, 28);
	CHECK(maps == 4 && requests == 4 && sleeps == 4, 29);

    /* The kernel may return a successful capacity-limited physical prefix.
     * Never submit it or report the original request completed. */
    map_mode = 2;
    CHECK(virtio_blk_transfer(1, 0, 0, SELF, (iovec_t *)v, 2, 0) == EINVAL, 54);
    CHECK(maps == 5 && requests == 4 && sleeps == 4, 55);

    /* One virtual vector may map to multiple physical spans. */
    map_mode = 1; v[0].iov_size = sizeof(data);
    for (unsigned i = 0; i < sizeof(data); i++) data[i] = (unsigned char)(i + 73);
    CHECK(virtio_blk_transfer(1, 1, 0, SELF, (iovec_t *)v, 1, 0) == 1024, 56);
    CHECK(last_access == VUA_READ && maps == 6 && requests == 5 && sleeps == 5, 57);
    for (unsigned i=0; i<1024; i++) CHECK(disk[1024+i] == (unsigned char)(i+73), 58);
    memset(data,0,sizeof(data));
    CHECK(virtio_blk_transfer(1, 0, 0, SELF, (iovec_t *)v, 1, 0) == 1024, 59);
    CHECK(last_access == VUA_WRITE && maps == 7 && requests == 6 && sleeps == 6, 60);
    for (unsigned i=0; i<1024; i++) CHECK(data[i] == (unsigned char)(i+73), 61);
    map_mode = 0; v[0].iov_size = VIRTIO_BLK_BLOCK_SIZE;

	/* Ordinary EOF and empty vector are local completions. */
	CHECK(virtio_blk_transfer(1, 0, 1536, SELF, (iovec_t *)v, 1, 0) == 0, 30);
	CHECK(virtio_blk_transfer(1, 0, 0, SELF, (iovec_t *)v, 0, 0) == 0, 31);
	CHECK(maps == 7 && requests == 6 && sleeps == 6, 32);
	CHECK(virtio_blk_flush() == OK && requests == 7 && sleeps == 7 && flushes == 1, 33);
    /* Last close must propagate actual durability errors while releasing
     * its open reference and reducing workers regardless of the result. */
    open_count = 2; flush_status = VIRTIO_BLK_S_IOERR;
    CHECK(virtio_blk_close(1) == OK && open_count == 1 && flushes == 1 && worker_changes == 0, 41);
    CHECK(virtio_blk_close(1) == EIO && open_count == 0 && flushes == 2 && last_workers == 1, 42);
    CHECK(worker_changes == 1 && sleeps == 8 && terminations == 0, 43);
    CHECK(virtio_blk_close(1) == EINVAL && flushes == 2 && worker_changes == 1, 44);
    open_count = 1; flush_status = VIRTIO_BLK_S_OK; flush_submit_error = EBUSY;
    CHECK(virtio_blk_close(0) == EBUSY && open_count == 0 && flushes == 3 && sleeps == 8, 45);
    CHECK(worker_changes == 2 && last_workers == 1, 46);
    open_count = 1; flush_submit_error = 0;
    CHECK(virtio_blk_close(1) == OK && open_count == 0 && flushes == 4 && sleeps == 9, 47);
    open_count = 1; flush_supported = 0;
    CHECK(virtio_blk_close(1) == OK && open_count == 0 && flushes == 4 && worker_changes == 4, 48);
    CHECK(virtio_blk_flush() == EOPNOTSUPP && flushes == 4, 49);
    open_count = 1; flush_supported = 1; flush_status = VIRTIO_BLK_S_IOERR; terminating = 1;
    CHECK(virtio_blk_close(0) == EIO && open_count == 0 && flushes == 5 && terminations == 1, 50);
	finish(0);
}
#ifdef VIRTIO_BLK_HOST_FIXTURE
int main(void) { fixture_entry(); return 1; }
#endif
