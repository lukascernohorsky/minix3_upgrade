/*-
 * Copyright (c) 2008, Pyun YongHyeon <yongari@FreeBSD.org>
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice unmodified, this list of conditions, and the following
 *    disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
 * ARE DISCLAIMED.  IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
 * OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
 * HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
 * LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
 * OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
 * SUCH DAMAGE.

 */

/* CPU staging, not hardware activation. Pinned sources as in ale_tx_wire.h. */
#include <errno.h>
#include "ale_tx_wire.h"

static void
put_le32(uint8_t *p, uint32_t value)
{
    unsigned int i;
    for (i = 0; i < 4; ++i)
        p[i] = (uint8_t)(value >> (i * 8U));
}

static uint32_t
get_le32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
        ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static int
valid_flow(const struct ale_tx_flow *flow)
{
    const struct ale_tx_packets *queue;
    uint32_t first, unpublished, remaining;
    int error;

    if (flow == NULL || flow->next_ticket == 0 || flow->publish_ticket == 0 ||
        flow->publish_ticket > flow->next_ticket)
        return 0;
    queue = &flow->packets;
    /* Peek validates the underlying cursor and first packet accounting. */
    error = ale_tx_packets_peek(queue, &first);
    if (error != 0 && error != ENOENT)
        return 0;
    if (queue->cursor.pending > queue->cursor.entries - ALE_TX_WIRE_GUARD ||
        flow->published_packets > queue->packets ||
        flow->published_slots > queue->cursor.pending ||
        flow->published_slots < flow->published_packets ||
        flow->published_slots > flow->published_packets * ALE_PLAN_TX_MAX_SEGMENTS ||
        flow->observed > flow->published_slots)
        return 0;
    unpublished = queue->packets - flow->published_packets;
    remaining = queue->cursor.pending - flow->published_slots;
    if (flow->next_ticket - flow->publish_ticket != unpublished ||
        remaining < unpublished || remaining > unpublished * ALE_PLAN_TX_MAX_SEGMENTS)
        return 0;
    return error == ENOENT ? flow->observed == 0 : flow->observed < first;
}

int
ale_tx_flow_init(uint32_t entries, struct ale_tx_flow *flow)
{
    struct ale_tx_flow result = {0};
    int error;

    if (flow == NULL)
        return EINVAL;
    error = ale_tx_packets_init(entries, &result.packets);
    if (error != 0)
        return error;
    result.next_ticket = result.publish_ticket = 1;
    *flow = result;
    return 0;
}

int
ale_tx_flow_admit(struct ale_tx_flow *flow,
    const struct ale_tx_segment *segments, uint32_t count,
    struct ale_tx_wire_batch *batch)
{
    struct ale_tx_wire_batch result = {0};
    const struct ale_tx_cursor *cursor;
    uint32_t i, total = 0, len;
    int error;

    if (!valid_flow(flow) || segments == NULL || batch == NULL ||
        count == 0 || count > ALE_PLAN_TX_MAX_SEGMENTS)
        return EINVAL;
    if (flow->next_ticket == UINT64_MAX)
        return EOVERFLOW; /* never reuse a ticket after wrap */
    cursor = &flow->packets.cursor;
    /* Device reserve is deliberately stricter than the generic CPU ring. */
    if (count > cursor->entries - ALE_TX_WIRE_GUARD - cursor->pending)
        return ENOSPC;
    for (i = 0; i < count; ++i) {
        len = segments[i].length;
        if (len == 0 || len > ALE_TX_WIRE_LENGTH_MASK ||
            len > ALE_TX_WIRE_MAX_FRAME - total ||
            segments[i].address > UINT64_MAX - (len - 1U))
            return EINVAL;
        total += len;
        /* NetBSD tx_desc: address64, length32, flags32, all LE. Only
         * the final segment has EOP; all offload bits remain zero. */
        result.index[i] = (cursor->producer + i) % cursor->entries;
        put_le32(result.bytes[i], (uint32_t)segments[i].address);
        put_le32(result.bytes[i] + 4, (uint32_t)(segments[i].address >> 32));
        put_le32(result.bytes[i] + 8, len);
        put_le32(result.bytes[i] + 12, i + 1U == count ? ALE_TX_WIRE_EOP : 0U);
    }
    if (total < ALE_TX_WIRE_MIN_FRAME)
        return EINVAL;
    result.ticket = flow->next_ticket;
    result.count = count;
    result.packet_bytes = total;
    /* All wire/address/length checks precede any metadata change. */
    error = ale_tx_packets_push(&flow->packets, count);
    if (error != 0)
        return error;
    flow->next_ticket++;
    *batch = result;
    return 0;
}

int
ale_tx_flow_publish_verified(struct ale_tx_flow *flow,
    const struct ale_tx_wire_batch *batch)
{
    const struct ale_tx_packets *queue;
    uint32_t first, i;

    if (!valid_flow(flow) || batch == NULL ||
        batch->ticket != flow->publish_ticket ||
        flow->publish_ticket == flow->next_ticket ||
        batch->count == 0 || batch->count > ALE_PLAN_TX_MAX_SEGMENTS)
        return EINVAL;
    queue = &flow->packets;
    if (queue->slots[(queue->first + flow->published_packets) %
        queue->cursor.entries] != batch->count ||
        batch->count > queue->cursor.pending - flow->published_slots)
        return EINVAL;
    first = (queue->cursor.consumer + flow->published_slots) % queue->cursor.entries;
    for (i = 0; i < batch->count; ++i) {
        if (batch->index[i] != (first + i) % queue->cursor.entries)
            return EINVAL;
    }
    /* Caller confirms actual publication; this function writes no DMA or
     * hardware. A publication failure must quarantine/reset externally. */
    flow->published_slots += batch->count;
    flow->published_packets++;
    flow->publish_ticket++;
    return 0;
}

/* Confirm the budget does not reach unpublished packet metadata even if
 * CPU-side publication counters are inconsistent. Scan only the selected
 * prefix (including a partially covered final packet), not the whole ring. */
static int
published_budget_valid(const struct ale_tx_flow *flow, uint32_t budget)
{
    const struct ale_tx_packets *queue = &flow->packets;
    uint32_t i, count, slots = 0;

    for (i = 0; slots < budget && i < flow->published_packets; ++i) {
        count = queue->slots[(queue->first + i) % queue->cursor.entries];
        if (count == 0 || count > ALE_PLAN_TX_MAX_SEGMENTS ||
            count > flow->published_slots - slots)
            return 0;
        if (count > budget - slots)
            return 1;
        slots += count;
    }
    return slots == budget;
}

static int
complete_index(struct ale_tx_flow *flow, uint32_t index,
    struct ale_tx_retire_result *retired)
{
    const struct ale_tx_cursor *cursor;
    struct ale_tx_retire_result result;
    uint32_t distance;
    int error;

    if (!valid_flow(flow) || retired == NULL)
        return EINVAL;
    cursor = &flow->packets.cursor;
    if (index >= cursor->entries)
        return EIO;
    distance = (index + cursor->entries - cursor->consumer) % cursor->entries;
    /* Never retire unpublished reservations. A backwards index into a
     * previously observed partial packet cannot qualify completion. */
    if (distance > flow->published_slots || distance < flow->observed ||
        !published_budget_valid(flow, distance))
        return EIO;
    error = ale_tx_packets_retire_prefix(&flow->packets, distance, &result);
    if (error != 0)
        return error;
    flow->published_slots -= result.slots;
    flow->published_packets -= result.packets;
    flow->observed = distance - result.slots;
    *retired = result;
    return 0;
}

int
ale_tx_flow_complete_cmb(struct ale_tx_flow *flow, const uint8_t *cmb,
    size_t bytes, struct ale_tx_retire_result *retired)
{
    if (cmb == NULL || bytes != ALE_PLAN_CMB_BYTES)
        return EINVAL;
    /* NetBSD ale_txeof masks the 10-bit CMB index field. */
    return complete_index(flow, get_le32(cmb) & ALE_TX_WIRE_CONS_MASK, retired);
}

int
ale_tx_flow_complete_mmio(struct ale_tx_flow *flow, uint16_t index,
    struct ale_tx_retire_result *retired)
{
    /* NetBSD's CMB-bug workaround reads the 16-bit consumer register. */
    return complete_index(flow, index, retired);
}
