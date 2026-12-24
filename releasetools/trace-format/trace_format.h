/* SPDX-License-Identifier: BSD-2-Clause */
#ifndef MINIX_OFFLINE_TRACE_FORMAT_H
#define MINIX_OFFLINE_TRACE_FORMAT_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define TRACE_WIRE_SIZE 8U
#define TRACE_BUCKET_LIMIT 1000000U

/* Synthetic coarse classes. No observation source or raw payload exists. */
enum trace_category { TRACE_SERVICE=1, TRACE_DRIVER=2, TRACE_IPC_TIMING=3 };
enum trace_outcome { TRACE_SUCCESS=0, TRACE_FAILED=1 };
struct trace_event {
    uint8_t category, outcome;
    uint32_t duration_us;
};
struct trace_bucket {
    uint32_t count, min_us, max_us;
    uint64_t total_us;
};
struct trace_summary {
    struct trace_bucket buckets[3][2];
};

/* Exact 8-byte wire representation; update output only on success. */
bool trace_encode(const struct trace_event *, uint8_t *, size_t);
bool trace_decode(const uint8_t *, size_t, struct trace_event *);
/* Caller initializes summary to zero. Each bucket has a fixed sample cap. */
bool trace_summary_add(struct trace_summary *, const struct trace_event *);
#endif
