/* SPDX-License-Identifier: BSD-2-Clause */
#include "trace_format.h"

static bool valid(const struct trace_event *event)
{
    return event && event->category >= TRACE_SERVICE &&
        event->category <= TRACE_IPC_TIMING &&
        event->outcome <= TRACE_FAILED;
}

bool trace_encode(const struct trace_event *event, uint8_t *out, size_t size)
{
    unsigned i;
    uint8_t wire[TRACE_WIRE_SIZE];
    if (!valid(event) || !out || size != TRACE_WIRE_SIZE) return false;
    wire[0]=1; wire[1]=event->category; wire[2]=event->outcome; wire[3]=0;
    for (i=0;i<4;i++) wire[4+i]=(uint8_t)(event->duration_us>>(8*i));
    for (i=0;i<TRACE_WIRE_SIZE;i++) out[i]=wire[i];
    return true;
}

bool trace_decode(const uint8_t *bytes, size_t size, struct trace_event *out)
{
    struct trace_event event={0};
    unsigned i;
    if (!bytes || !out || size != TRACE_WIRE_SIZE ||
        bytes[0]!=1 || bytes[3]!=0) return false;
    event.category=bytes[1];
    event.outcome=bytes[2];
    for (i=0;i<4;i++) event.duration_us|=(uint32_t)bytes[4+i]<<(8*i);
    if (!valid(&event)) return false;
    *out=event;
    return true;
}

bool trace_summary_add(struct trace_summary *summary, const struct trace_event *event)
{
    struct trace_bucket *bucket;
    if (!summary || !valid(event)) return false;
    bucket=&summary->buckets[event->category-1][event->outcome];
    if (bucket->count>=TRACE_BUCKET_LIMIT) return false;
    if (!bucket->count || event->duration_us<bucket->min_us)
        bucket->min_us=event->duration_us;
    if (!bucket->count || event->duration_us>bucket->max_us)
        bucket->max_us=event->duration_us;
    bucket->count++;
    bucket->total_us+=event->duration_us;
    return true;
}
