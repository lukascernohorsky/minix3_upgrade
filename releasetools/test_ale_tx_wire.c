/* Exercise exact production TX wire staging and packet-completion accounting.
 * All addresses and index samples here are synthetic CPU data, never DMA. */
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "ale_tx_wire.h"

static void
segments(struct ale_tx_segment *s, unsigned int n)
{
    unsigned int i;
    for (i = 0; i < n; ++i) {
        s[i].address = UINT64_C(0x1234567800001000) + i * 0x100;
        s[i].length = 60;
    }
}

static void
check_unchanged(const struct ale_tx_flow *flow,
    const struct ale_tx_flow *saved, const struct ale_tx_wire_batch *batch,
    const struct ale_tx_wire_batch *before)
{
    assert(!memcmp(flow, saved, sizeof(*flow)));
    assert(!memcmp(batch, before, sizeof(*batch)));
}

static int
admit_publish(struct ale_tx_flow *flow, const struct ale_tx_segment *s,
    uint32_t count, struct ale_tx_wire_batch *batch)
{
    int error = ale_tx_flow_admit(flow, s, count, batch);
    if (error != 0) return error;
    return ale_tx_flow_publish_verified(flow, batch);
}

static void
test_wire(void)
{
    const uint8_t expected[2][16] = {
        {0x08,0x07,0x06,0x05,0x04,0x03,0x02,0x01,0x00,0x02,0,0,0,0,0,0},
        {0x18,0x17,0x16,0x15,0x14,0x13,0x12,0x11,0xee,0x03,0,0,1,0,0,0}
    };
    struct ale_tx_flow flow, saved;
    struct ale_tx_wire_batch batch, before;
    struct ale_tx_segment s[32] = {
        {UINT64_C(0x0102030405060708), 512},
        {UINT64_C(0x1112131415161718), 1006}
    };
    unsigned int n;

    assert(ale_tx_flow_init(256, &flow) == 0);
    assert(admit_publish(&flow, s, 2, &batch) == 0);
    assert(batch.count == 2 && batch.packet_bytes == 1518);
    assert(batch.index[0] == 0 && batch.index[1] == 1);
    assert(!memcmp(batch.bytes, expected, sizeof(expected)));
    for (n = 2; n < ALE_PLAN_TX_MAX_SEGMENTS; ++n) {
        uint8_t zeros[ALE_PLAN_TX_DESC_BYTES] = {0};
        assert(!batch.index[n] && !memcmp(batch.bytes[n], zeros, sizeof(zeros)));
    }
    assert(flow.packets.cursor.pending == 2 && flow.packets.packets == 1);
    memcpy(&saved, &flow, sizeof(saved));
    memset(&batch, 0x55, sizeof(batch)); memcpy(&before, &batch, sizeof(before));
    assert(admit_publish(&flow, s, 0, &batch) == EINVAL);
    assert(admit_publish(&flow, NULL, 1, &batch) == EINVAL);
    assert(admit_publish(&flow, s, 33, &batch) == EINVAL);
    s[0].length = 0;
    assert(admit_publish(&flow, s, 1, &batch) == EINVAL);
    s[0].length = 13;
    assert(admit_publish(&flow, s, 1, &batch) == EINVAL);
    s[0].length = 513;
    assert(admit_publish(&flow, s, 2, &batch) == EINVAL);
    s[0].length = ALE_TX_WIRE_LENGTH_MASK + 1U;
    assert(admit_publish(&flow, s, 1, &batch) == EINVAL);
    s[0].length = 60; s[0].address = UINT64_MAX - 58;
    assert(admit_publish(&flow, s, 1, &batch) == EINVAL);
    check_unchanged(&flow, &saved, &batch, &before);
    s[0].address = UINT64_MAX - 59;
    assert(admit_publish(&flow, s, 1, &batch) == 0);
    assert(batch.bytes[0][7] == 0xff && batch.bytes[0][12] == 1);
}

static void
test_completion(void)
{
    struct ale_tx_flow flow, saved;
    struct ale_tx_wire_batch batch;
    struct ale_tx_retire_result result, before;
    struct ale_tx_segment s[3];
    uint8_t cmb[5] = {0xff,0xff,0xff,0xff,0xff};
    unsigned int i;

    segments(s, 3);
    assert(ale_tx_flow_init(32, &flow) == 0);
    assert(admit_publish(&flow, s, 3, &batch) == 0);
    assert(admit_publish(&flow, s, 2, &batch) == 0);
    assert(admit_publish(&flow, s, 1, &batch) == 0);
    assert(ale_tx_flow_complete_mmio(&flow, 2, &result) == 0);
    assert(result.slots == 0 && result.packets == 0 && flow.observed == 2);
    assert(ale_tx_flow_complete_mmio(&flow, 2, &result) == 0);
    assert(!result.slots && !result.packets && flow.observed == 2);
    memcpy(&saved, &flow, sizeof(saved)); result.slots=99; result.packets=99; before=result;
    for (i = 0; i < 32; ++i) {
        if (i >= 2 && i <= 6) continue;
        assert(ale_tx_flow_complete_mmio(&flow, (uint16_t)i, &result) == EIO);
        assert(!memcmp(&flow, &saved, sizeof(flow)) && !memcmp(&result,&before,sizeof(result)));
    }
    assert(ale_tx_flow_complete_mmio(&flow, 32, &result) == EIO);
    assert(ale_tx_flow_complete_mmio(&flow, UINT16_MAX, &result) == EIO);
    assert(ale_tx_flow_complete_cmb(&flow, cmb, 4, &result) == EIO);
    assert(ale_tx_flow_complete_cmb(&flow, cmb, 3, &result) == EINVAL);
    assert(ale_tx_flow_complete_cmb(&flow, cmb, 5, &result) == EINVAL);
    assert(ale_tx_flow_complete_cmb(&flow, NULL, 4, &result) == EINVAL);
    assert(!memcmp(&flow, &saved, sizeof(flow)) && !memcmp(&result,&before,sizeof(result)));
    /* Upper CMB bits are not part of the 10-bit index. Unaligned CPU
     * snapshot pointer is intentional; the implementation reads bytes. */
    cmb[1] = 4; cmb[2] = 0xfc; cmb[3] = 0x55; cmb[4] = 0x77;
    assert(ale_tx_flow_complete_cmb(&flow, cmb+1, 4, &result) == 0);
    assert(result.packets == 1 && result.slots == 3 && flow.observed == 1);
    assert(flow.packets.cursor.consumer == 3 && flow.packets.cursor.pending == 3);
    assert(ale_tx_flow_complete_mmio(&flow, 3, &result) == EIO);
    assert(ale_tx_flow_complete_mmio(&flow, 6, &result) == 0);
    assert(result.packets == 2 && result.slots == 3 && !flow.observed);
    assert(!flow.packets.cursor.pending && flow.packets.cursor.consumer == 6);
    assert(ale_tx_flow_complete_mmio(&flow, 6, &result) == 0 && !result.packets && !result.slots);
    assert(ale_tx_flow_complete_mmio(&flow, 7, &result) == EIO);
}

static void
test_publication(void)
{
    struct ale_tx_flow flow, saved;
    struct ale_tx_wire_batch a,b,stale;
    struct ale_tx_segment s[3];
    struct ale_tx_retire_result ret, before;
    segments(s,3);
    assert(ale_tx_flow_init(32,&flow)==0);
    assert(ale_tx_flow_admit(&flow,s,3,&a)==0);
    assert(ale_tx_flow_admit(&flow,s,2,&b)==0);
    assert(a.ticket==1 && b.ticket==2 && !flow.published_slots);
    memcpy(&saved,&flow,sizeof(saved)); ret.slots=ret.packets=99; before=ret;
    assert(ale_tx_flow_complete_mmio(&flow,1,&ret)==EIO);
    assert(!memcmp(&flow,&saved,sizeof(flow)) && !memcmp(&ret,&before,sizeof(ret)));
    assert(ale_tx_flow_publish_verified(&flow,&b)==EINVAL);
    stale=a; stale.count=2; assert(ale_tx_flow_publish_verified(&flow,&stale)==EINVAL);
    stale=a; ++stale.index[1]; assert(ale_tx_flow_publish_verified(&flow,&stale)==EINVAL);
    assert(!memcmp(&flow,&saved,sizeof(flow)));
    assert(ale_tx_flow_publish_verified(&flow,&a)==0);
    assert(flow.published_slots==3 && flow.published_packets==1);
    assert(ale_tx_flow_publish_verified(&flow,&a)==EINVAL);
    assert(ale_tx_flow_complete_mmio(&flow,4,&ret)==EIO);
    assert(ale_tx_flow_complete_mmio(&flow,2,&ret)==0 && !ret.slots && flow.observed==2);
    assert(ale_tx_flow_complete_mmio(&flow,3,&ret)==0 && ret.slots==3 && !flow.published_slots);
    assert(ale_tx_flow_complete_mmio(&flow,5,&ret)==EIO);
    assert(ale_tx_flow_publish_verified(&flow,&b)==0);
    assert(ale_tx_flow_complete_mmio(&flow,5,&ret)==0 && ret.slots==2 && !flow.published_slots);
    assert(ale_tx_flow_publish_verified(&flow,&b)==EINVAL);
    /* A never-reused ticket also rejects old batches with the same ring index. */
    stale=a;
    for(unsigned int i=0;i<27;++i) {
        assert(admit_publish(&flow,s,1,&b)==0);
        assert(ale_tx_flow_complete_mmio(&flow,(uint16_t)flow.packets.cursor.producer,&ret)==0);
    }
    assert(ale_tx_flow_admit(&flow,s,3,&a)==0 && a.index[0]==stale.index[0]);
    assert(ale_tx_flow_publish_verified(&flow,&stale)==EINVAL);
    assert(ale_tx_flow_publish_verified(&flow,&a)==0);
    assert(ale_tx_flow_complete_mmio(&flow,3,&ret)==0 && ret.slots==3);
    /* Explicit ticket exhaustion fails without reusing a generation. */
    flow.next_ticket=flow.publish_ticket=UINT64_MAX;
    memcpy(&saved,&flow,sizeof(saved));
    assert(ale_tx_flow_admit(&flow,s,1,&a)==EOVERFLOW && !memcmp(&flow,&saved,sizeof(flow)));
    /* Inconsistent publication counters cannot expose unpublished records. */
    assert(ale_tx_flow_init(32,&flow)==0);
    assert(admit_publish(&flow,s,1,&a)==0);
    assert(ale_tx_flow_admit(&flow,s,3,&b)==0);
    assert(ale_tx_flow_admit(&flow,s,2,&b)==0);
    flow.published_slots=4; /* only the first one-slot packet is published */
    memcpy(&saved,&flow,sizeof(saved)); ret.slots=ret.packets=99; before=ret;
    assert(ale_tx_flow_complete_mmio(&flow,4,&ret)==EIO);
    assert(!memcmp(&flow,&saved,sizeof(flow)) && !memcmp(&ret,&before,sizeof(ret)));
}

static unsigned int
test_ring(unsigned int entries)
{
    struct ale_tx_flow flow, saved, trial;
    struct ale_tx_wire_batch batch, before;
    struct ale_tx_retire_result result;
    struct ale_tx_segment s[32];
    unsigned int i, n, index, distance, tested=0;
    uint32_t first;

    segments(s, 32);
    for (i=0;i<32;++i) s[i].length=20;
    assert(ale_tx_flow_init(entries, &flow) == 0);
    for (i=0;i<entries-3U;++i)
        assert(admit_publish(&flow, s, 1, &batch) == 0);
    memcpy(&saved,&flow,sizeof(saved)); memcpy(&before,&batch,sizeof(before));
    assert(admit_publish(&flow,s,1,&batch)==ENOSPC);
    check_unchanged(&flow,&saved,&batch,&before);
    index=flow.packets.cursor.producer;
    assert(index==entries-3U);
    assert(ale_tx_flow_complete_mmio(&flow,(uint16_t)index,&result)==0);
    assert(result.packets==index && result.slots==index && !flow.observed);
    /* Each legal segment count, with ring wrap and byte-exact EOP. */
    for(n=1;n<=ALE_PLAN_TX_MAX_SEGMENTS && n<=entries-3U;++n) {
        first=flow.packets.cursor.producer;
        assert(admit_publish(&flow,s,n,&batch)==0);
        for(i=0;i<n;++i) {
            assert(batch.index[i]==(first+i)%entries);
            assert(batch.bytes[i][8]==20 && batch.bytes[i][9]==0 && batch.bytes[i][10]==0 && batch.bytes[i][11]==0);
            assert(batch.bytes[i][12]==(i+1==n));
            assert(!batch.bytes[i][13] && !batch.bytes[i][14] && !batch.bytes[i][15]);
        }
        /* Every index in this ring: only current outstanding span accepted. */
        for(index=0;index<entries;++index) {
            memcpy(&trial,&flow,sizeof(trial));
            distance=(index+entries-first)%entries;
            if(distance>n) {
                result.packets=result.slots=99;
                assert(ale_tx_flow_complete_mmio(&trial,(uint16_t)index,&result)==EIO);
                assert(result.packets==99 && result.slots==99 && !memcmp(&trial,&flow,sizeof(flow)));
            } else {
                assert(ale_tx_flow_complete_mmio(&trial,(uint16_t)index,&result)==0);
                assert(result.packets==(distance==n) && result.slots==(distance==n?n:0));
                assert(trial.observed==(distance==n?0:distance));
            }
            ++tested;
        }
        assert(ale_tx_flow_complete_mmio(&flow,(uint16_t)flow.packets.cursor.producer,&result)==0);
        assert(result.packets==1 && result.slots==n && !flow.observed);
    }
    return tested;
}

int main(void)
{
    unsigned int tested;
    struct ale_tx_flow flow;
    assert(ALE_TX_WIRE_GUARD==3U);
    assert(ale_tx_flow_init(31,&flow)==EINVAL);
    assert(ale_tx_flow_init(33,&flow)==EINVAL);
    assert(ale_tx_flow_init(1024,&flow)==EINVAL);
    test_wire(); test_completion(); test_publication();
    tested=test_ring(32)+test_ring(256)+test_ring(1020);
    printf("ALE actual TX wire staging and %u consumer-index combinations passed\n", tested);
    return 0;
}
