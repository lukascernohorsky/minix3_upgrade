/* SPDX-License-Identifier: BSD-2-Clause */
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "trace_format.h"

int main(void)
{
    struct trace_summary summary={0};
    struct trace_event event={TRACE_DRIVER,TRACE_SUCCESS,1000}, decoded={0};
    const uint8_t want[TRACE_WIRE_SIZE]={1,2,0,0,0xe8,3,0,0};
    uint8_t bytes[TRACE_WIRE_SIZE]={0};
    assert(trace_encode(&event,bytes,sizeof(bytes)));
    assert(memcmp(bytes,want,sizeof(bytes))==0);
    assert(trace_decode(bytes,sizeof(bytes),&decoded));
    assert(decoded.category==event.category && decoded.outcome==event.outcome &&
        decoded.duration_us==1000);
    assert(trace_summary_add(&summary,&decoded));
    decoded.duration_us=2000;
    assert(trace_summary_add(&summary,&decoded));
    decoded.duration_us=500;
    assert(trace_summary_add(&summary,&decoded));
    assert(summary.buckets[1][0].count==3 && summary.buckets[1][0].min_us==500 &&
        summary.buckets[1][0].max_us==2000 && summary.buckets[1][0].total_us==3500);
    decoded.outcome=TRACE_FAILED; decoded.duration_us=150;
    assert(trace_summary_add(&summary,&decoded));
    assert(summary.buckets[1][1].count==1 && summary.buckets[1][1].total_us==150);
    decoded.category=TRACE_SERVICE; decoded.outcome=TRACE_SUCCESS; decoded.duration_us=0;
    assert(trace_summary_add(&summary,&decoded));
    assert(summary.buckets[0][0].count==1 && summary.buckets[0][0].min_us==0);
    assert(!trace_decode(bytes,sizeof(bytes)-1,&decoded) && decoded.category==TRACE_SERVICE);
    summary.buckets[0][0].count=TRACE_BUCKET_LIMIT;
    assert(!trace_summary_add(&summary,&decoded) && summary.buckets[0][0].count==TRACE_BUCKET_LIMIT);
    puts("PASS: fixed versioned trace record and bounded synthetic aggregates");
    return 0;
}
