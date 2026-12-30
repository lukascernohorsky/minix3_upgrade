/*
 * CPU-only modern VirtIO balloon metadata and bounded count controller.
 * MINIX BSD license. No allocation, page ownership or balloon operations.
 */
#ifndef MINIX_LIBVIRTIO_BALLOON_CORE_H
#define MINIX_LIBVIRTIO_BALLOON_CORE_H

#include <stddef.h>
#include <stdint.h>

#define VIRTIO_BALLOON_BASE_CONFIG_BYTES 8U
#define VIRTIO_BALLOON_PAGE_BYTES UINT64_C(4096)
#define VIRTIO_BALLOON_STAT_BYTES 10U
#define VIRTIO_BALLOON_STAT_MAX_RECORDS 16U
#define VIRTIO_BALLOON_STAT_BASIC_COUNT 8U

enum virtio_balloon_stat_index {
	VIRTIO_BALLOON_STAT_SWAP_IN = 0,
	VIRTIO_BALLOON_STAT_SWAP_OUT,
	VIRTIO_BALLOON_STAT_MAJOR_FAULTS,
	VIRTIO_BALLOON_STAT_MINOR_FAULTS,
	VIRTIO_BALLOON_STAT_FREE_MEMORY,
	VIRTIO_BALLOON_STAT_TOTAL_MEMORY,
	VIRTIO_BALLOON_STAT_AVAILABLE_MEMORY,
	VIRTIO_BALLOON_STAT_CACHES
};

struct virtio_balloon_config_metadata {
	uint32_t requested_pages, reported_pages;
	uint64_t requested_bytes, reported_bytes;
	/* Signed requested minus reported difference, for status only. */
	int64_t difference_bytes;
};

struct virtio_balloon_statistics {
	uint32_t valid; /* Bits indexed by enum virtio_balloon_stat_index. */
	/* Wire values unchanged; byte counters and event counters differ. */
	uint64_t value[VIRTIO_BALLOON_STAT_BASIC_COUNT];
};

/*
 * Display-oriented summary of supplied memory-size gauge metadata.
 * Presence follows the original statistics bits. The optional
 * arithmetic total-minus-free complement is not equivalent to memory
 * available for new applications, reclaimable memory, or usage policy.
 * No observations of actual memory, pressure assessment or allocation.
 */
struct virtio_balloon_memory_summary {
	uint32_t valid;
	uint64_t total_bytes, free_bytes, available_bytes, cache_bytes;
	int complement_present;
	uint64_t total_minus_free_bytes;
};

int virtio_balloon_memory_summary(const struct virtio_balloon_statistics *,
    struct virtio_balloon_memory_summary *);

/*
 * Arithmetic differences of two supplied counter snapshots from the
 * same independently established source and counter lifetime. Only
 * swap-byte and page-fault counters are included. Gauges (memory sizes)
 * are not counters. Missing or decreasing counters have no difference.
 * This is reporting metadata, not a rate, memory-pressure assessment,
 * allocation/reclaim recommendation or page operation.
 */
#define VIRTIO_BALLOON_COUNTER_COUNT 4U
struct virtio_balloon_counter_delta {
	uint32_t valid; /* Bits indexed by the first four statistics. */
	uint64_t value[VIRTIO_BALLOON_COUNTER_COUNT];
};

int virtio_balloon_counter_delta(const struct virtio_balloon_statistics *,
    const struct virtio_balloon_statistics *,
    struct virtio_balloon_counter_delta *);

/*
 * Decode an independently obtained coherent modern little-endian copy of
 * the base config fields, or an already available CPU-owned statistics
 * sequence. The fixed 4-KiB wire unit is independent of native page size.
 * No optional config fields, grant/VM state, device writes, statistics
 * publication or transport activation. Raw count differences are not a
 * memory allocation or release recommendation. Caller owns lifecycle and
 * feature negotiation. Output is published only on success.
 */
uint64_t virtio_balloon_pages_to_bytes(uint32_t);
int virtio_balloon_bytes_to_pages(uint64_t, uint32_t *);
int virtio_balloon_config_decode(const uint8_t *, size_t,
    struct virtio_balloon_config_metadata *);
int virtio_balloon_statistics_decode(const uint8_t *, size_t,
    struct virtio_balloon_statistics *);

/* Bounded count-only controller for a future Balloon service. It never
 * supplies page addresses, maps memory, sends device requests or attests a
 * fence. Only an independently established VM completion may be recorded.
 * Start at zero for a fresh, verified empty instance; do not reinitialize
 * a stopped or uncertain incarnation to recover ownership. */
#define VIRTIO_BALLOON_CONTROL_MAX_PAGES 16384U /* 64 MiB */
#define VIRTIO_BALLOON_CONTROL_MAX_BATCH 512U   /* 2 MiB */

enum virtio_balloon_direction {
	VIRTIO_BALLOON_IDLE = 0, VIRTIO_BALLOON_INFLATE, VIRTIO_BALLOON_DEFLATE
};
struct virtio_balloon_step {
	enum virtio_balloon_direction direction;
	uint32_t pages;
	uint64_t serial;
};
struct virtio_balloon_control {
	uint32_t cap_pages, batch_pages, floor_pages, target_pages, confirmed_pages;
	uint64_t serial;
	struct virtio_balloon_step pending;
	int stopped;
};
int virtio_balloon_control_init(struct virtio_balloon_control *, uint32_t,
    uint32_t, uint32_t);
int virtio_balloon_control_target(struct virtio_balloon_control *, uint32_t);
/* free_pages is a current independent VM count, not the host report. */
int virtio_balloon_control_plan(struct virtio_balloon_control *, uint32_t,
    struct virtio_balloon_step *);
/* Only call for a definitive, independently verified VM outcome, NOT a
 * raw device ACK. An uncertain outcome must stop the controller. */
int virtio_balloon_control_record(struct virtio_balloon_control *,
    const struct virtio_balloon_step *, int committed);
void virtio_balloon_control_stop(struct virtio_balloon_control *);

#endif
