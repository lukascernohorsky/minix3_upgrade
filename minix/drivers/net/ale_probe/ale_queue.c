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

/* CPU-only sizing and cursor bookkeeping. Never allocate or touch MMIO. */
#include <errno.h>
#include <stddef.h>

#include "ale_queue.h"

static int
valid_entries(uint32_t entries)
{
    return entries >= ALE_PLAN_TX_MIN && entries <= ALE_PLAN_TX_MAX &&
        entries % 4U == 0;
}

static uint32_t
round_rx_size(uint32_t bytes)
{
    /* Only bounded standard-frame geometry constants reach this helper. */
    return ((bytes + ALE_PLAN_RX_ALIGN - 1U) / ALE_PLAN_RX_ALIGN) *
        ALE_PLAN_RX_ALIGN;
}

static uint32_t
rx_page_bytes(void)
{
    return round_rx_size(ALE_PLAN_MAX_FRAME) * ALE_PLAN_RX_FRAMES;
}

static uint32_t
rx_backing_bytes(void)
{
    /* Follow the non-jumbo backing-tail sizing in NetBSD ale_dma_alloc. */
    return round_rx_size(rx_page_bytes() + ALE_PLAN_MAX_FRAME);
}

int
ale_queue_plan_make(uint32_t entries, struct ale_queue_plan *plan)
{
    struct ale_queue_plan result;

    if (plan == NULL || !valid_entries(entries))
        return EINVAL;

    result.tx_entries = entries;
    result.tx_usable_entries = entries - 1U;
    result.tx_ring_bytes = entries * ALE_PLAN_TX_DESC_BYTES;
    result.tx_align = ALE_PLAN_TX_ALIGN;
    result.tx_max_segments = ALE_PLAN_TX_MAX_SEGMENTS;
    if (result.tx_max_segments > result.tx_usable_entries)
        result.tx_max_segments = result.tx_usable_entries;
    result.rx_pages = ALE_PLAN_RX_PAGES;
    result.rx_page_bytes = rx_page_bytes();
    /* The nominal page size excludes the extra backing tail. */
    result.rx_backing_bytes = rx_backing_bytes();
    result.rx_align = ALE_PLAN_RX_ALIGN;
    result.rx_max_record_bytes = round_rx_size(ALE_PLAN_RX_STATUS_BYTES +
        ALE_PLAN_MAX_FRAME);
    result.cmb_bytes = ALE_PLAN_CMB_BYTES;
    result.cmb_align = ALE_PLAN_CMB_ALIGN;
    *plan = result;
    return 0;
}

static int
valid_cursor(const struct ale_tx_cursor *cursor)
{
    return cursor != NULL && valid_entries(cursor->entries) &&
        cursor->producer < cursor->entries &&
        cursor->consumer < cursor->entries &&
        cursor->pending < cursor->entries &&
        cursor->producer == (cursor->consumer + cursor->pending) %
            cursor->entries;
}

int
ale_tx_cursor_init(uint32_t entries, struct ale_tx_cursor *cursor)
{
    struct ale_tx_cursor result = {0};

    if (cursor == NULL || !valid_entries(entries))
        return EINVAL;
    result.entries = entries;
    *cursor = result;
    return 0;
}

int
ale_tx_cursor_reserve(struct ale_tx_cursor *cursor, uint32_t count)
{
    if (!valid_cursor(cursor) || count == 0)
        return EINVAL;
    if (count > cursor->entries - 1U - cursor->pending)
        return ENOSPC;
    cursor->producer = (cursor->producer + count) % cursor->entries;
    cursor->pending += count;
    return 0;
}

int
ale_tx_cursor_retire(struct ale_tx_cursor *cursor, uint32_t count)
{
    /* For CPU accounting after an independently qualified operation;
     * this does not accept or qualify a hardware completion.
     */
    if (!valid_cursor(cursor) || count == 0 || count > cursor->pending)
        return EINVAL;
    cursor->consumer = (cursor->consumer + count) % cursor->entries;
    cursor->pending -= count;
    return 0;
}


static int
valid_packets(const struct ale_tx_packets *queue)
{
    return queue != NULL && valid_cursor(&queue->cursor) &&
        queue->first < queue->cursor.entries &&
        queue->packets <= queue->cursor.pending &&
        queue->cursor.pending <= queue->packets * ALE_PLAN_TX_MAX_SEGMENTS;
}

int
ale_tx_packets_init(uint32_t entries, struct ale_tx_packets *queue)
{
    struct ale_tx_packets result = {0};
    int error;

    if (queue == NULL)
        return EINVAL;
    error = ale_tx_cursor_init(entries, &result.cursor);
    if (error != 0)
        return error;
    *queue = result;
    return 0;
}

int
ale_tx_packets_push(struct ale_tx_packets *queue, uint32_t slots)
{
    uint32_t next;
    int error;

    if (!valid_packets(queue) || slots == 0 ||
        slots > ALE_PLAN_TX_MAX_SEGMENTS)
        return EINVAL;
    next = (queue->first + queue->packets) % queue->cursor.entries;
    if (queue->slots[next] != 0)
        return EINVAL;
    error = ale_tx_cursor_reserve(&queue->cursor, slots);
    if (error != 0)
        return error;
    queue->slots[next] = (uint8_t)slots;
    queue->packets++;
    return 0;
}

static int
valid_packet_count(uint32_t count, uint32_t pending, uint32_t packets)
{
    uint32_t remaining;

    if (packets == 0 || count == 0 ||
        count > ALE_PLAN_TX_MAX_SEGMENTS || count > pending)
        return 0;
    remaining = pending - count;
    return remaining >= packets - 1U &&
        remaining <= (packets - 1U) * ALE_PLAN_TX_MAX_SEGMENTS;
}

int
ale_tx_packets_peek(const struct ale_tx_packets *queue, uint32_t *slots)
{
    uint32_t count;

    if (slots == NULL || !valid_packets(queue))
        return EINVAL;
    if (queue->packets == 0)
        return ENOENT;
    count = queue->slots[queue->first];
    if (!valid_packet_count(count, queue->cursor.pending, queue->packets))
        return EINVAL;
    *slots = count;
    return 0;
}

int
ale_tx_packets_pop(struct ale_tx_packets *queue, uint32_t *slots)
{
    uint32_t count;
    int error;

    /* Only software-accounting retirement of one whole packet, after
     * independent future hardware-completion qualification. This function
     * takes no hardware index, completion flags or device data.
     */
    if (slots == NULL)
        return EINVAL;
    error = ale_tx_packets_peek(queue, &count);
    if (error != 0)
        return error;
    error = ale_tx_cursor_retire(&queue->cursor, count);
    if (error != 0)
        return error;
    queue->slots[queue->first] = 0;
    queue->first = (queue->first + 1U) % queue->cursor.entries;
    queue->packets--;
    *slots = count;
    return 0;
}


int
ale_tx_packets_retire_prefix(struct ale_tx_packets *queue, uint32_t budget,
    struct ale_tx_retire_result *retired)
{
    struct ale_tx_retire_result result = {0};
    uint32_t next, count, i;
    int error;

    /* Only independent CPU-accounting qualifications may determine this
     * prefix budget. Stop before a partially covered software packet.
     * This routine never accepts or interprets a device completion.
     */
    if (retired == NULL || !valid_packets(queue) ||
        budget > queue->cursor.pending)
        return EINVAL;

    /* Preflight the complete selected prefix before modifying the queue.
     * Scanning is bounded by the count of pending software packets.
     */
    next = queue->first;
    while (result.packets < queue->packets && result.slots < budget) {
        count = queue->slots[next];
        if (!valid_packet_count(count, queue->cursor.pending - result.slots,
            queue->packets - result.packets))
            return EINVAL;
        if (count > budget - result.slots)
            break;

        result.slots += count;
        result.packets++;
        next = (next + 1U) % queue->cursor.entries;
    }

    if (result.slots != 0) {
        error = ale_tx_cursor_retire(&queue->cursor, result.slots);
        if (error != 0)
            return error;
        for (i = 0; i < result.packets; ++i) {
            queue->slots[queue->first] = 0;
            queue->first = (queue->first + 1U) % queue->cursor.entries;
        }
        queue->packets -= result.packets;
    }

    *retired = result;
    return 0;
}


static int
rx_record_plan(uint32_t offset, uint32_t frame_bytes, int discard,
    struct ale_rx_record_plan *plan)
{
    struct ale_rx_record_plan result;

    /* Only independently qualified bounded non-jumbo lengths belong here.
     * A qualified discarded record may be shorter than a valid Ethernet
     * frame; it still occupies aligned status+payload space, but never
     * exposes a copy length (including for lengths smaller than the FCS).
     */
    if (plan == NULL || offset >= rx_page_bytes() ||
        offset % ALE_PLAN_RX_ALIGN != 0 ||
        (discard != 0 && discard != 1) ||
        (!discard && frame_bytes < ALE_PLAN_MIN_FRAME) || frame_bytes > ALE_PLAN_MAX_FRAME)
        return EINVAL;

    result.occupied_bytes = round_rx_size(ALE_PLAN_RX_STATUS_BYTES +
        frame_bytes);
    if (result.occupied_bytes > rx_backing_bytes() - offset)
        return EINVAL;

    result.record_offset = offset;
    result.frame_offset = offset + ALE_PLAN_RX_STATUS_BYTES;
    result.frame_bytes = frame_bytes;
    result.frame_no_fcs_bytes = discard ? 0 : frame_bytes - ALE_PLAN_FCS_BYTES;
    result.next_offset = offset + result.occupied_bytes;
    result.page_end = result.next_offset >= rx_page_bytes();
    *plan = result;
    return 0;
}

int
ale_rx_record_plan_make(uint32_t offset, uint32_t frame_bytes,
    struct ale_rx_record_plan *plan)
{
    return rx_record_plan(offset, frame_bytes, 0, plan);
}

int
ale_rx_page_cursor_init(uint32_t page, struct ale_rx_page_cursor *cursor)
{
    struct ale_rx_page_cursor result = {0};

    if (cursor == NULL || page >= ALE_PLAN_RX_PAGES)
        return EINVAL;
    result.page = page;
    *cursor = result;
    return 0;
}

static int
valid_rx_cursor(const struct ale_rx_page_cursor *cursor)
{
    return cursor != NULL && cursor->page < ALE_PLAN_RX_PAGES &&
        cursor->next_offset <= rx_backing_bytes() &&
        cursor->next_offset % ALE_PLAN_RX_ALIGN == 0 &&
        (cursor->finished == 0 || cursor->finished == 1) &&
        cursor->finished == (cursor->next_offset >= rx_page_bytes());
}

static int
rx_cursor_advance(struct ale_rx_page_cursor *cursor,
    uint32_t frame_bytes, int discard, struct ale_rx_record_plan *plan)
{
    struct ale_rx_record_plan result;
    int error;

    if (plan == NULL || !valid_rx_cursor(cursor))
        return EINVAL;
    if (cursor->finished)
        return ENOSPC;
    error = rx_record_plan(cursor->next_offset, frame_bytes, discard, &result);
    if (error != 0)
        return error;

    cursor->next_offset = result.next_offset;
    cursor->finished = result.page_end;
    /* Finishing a logical page never releases it or selects another;
     * eventual device ownership and completion are separate requirements.
     */
    *plan = result;
    return 0;
}


int
ale_rx_page_cursor_advance(struct ale_rx_page_cursor *cursor,
    uint32_t frame_bytes, struct ale_rx_record_plan *plan)
{
    return rx_cursor_advance(cursor, frame_bytes, 0, plan);
}

int
ale_rx_pair_valid(const struct ale_rx_page_pair *pair)
{
    uint32_t i;

    if (pair == NULL || pair->active >= ALE_PLAN_RX_PAGES)
        return 0;
    for (i = 0; i < ALE_PLAN_RX_PAGES; ++i) {
        const struct ale_rx_page_cursor *cursor = &pair->pages[i];

        if (!valid_rx_cursor(cursor) || cursor->page != i)
            return 0;
        /* An inactive logical page is either fresh or fully accounted;
         * we never abandon partially accounted records mid-page.
         */
        if (i != pair->active && !cursor->finished &&
            cursor->next_offset != 0)
            return 0;
    }
    return 1;
}

int
ale_rx_pair_init(struct ale_rx_page_pair *pair)
{
    struct ale_rx_page_pair result = {0};
    uint32_t i;
    int error;

    if (pair == NULL)
        return EINVAL;
    for (i = 0; i < ALE_PLAN_RX_PAGES; ++i) {
        error = ale_rx_page_cursor_init(i, &result.pages[i]);
        if (error != 0)
            return error;
    }
    *pair = result;
    return 0;
}

int
ale_rx_pair_advance_qualified(struct ale_rx_page_pair *pair,
    uint32_t frame_bytes, int discard, struct ale_rx_pair_step *step)
{
    struct ale_rx_pair_step result;
    int error;

    if (step == NULL || !ale_rx_pair_valid(pair))
        return EINVAL;
    result.page = pair->active;
    error = rx_cursor_advance(&pair->pages[pair->active], frame_bytes,
        discard, &result.record);
    if (error != 0)
        return error;

    /* Only the current software page advances, even at its end. */
    *step = result;
    return 0;
}

int
ale_rx_pair_advance(struct ale_rx_page_pair *pair, uint32_t frame_bytes,
    struct ale_rx_pair_step *step)
{
    return ale_rx_pair_advance_qualified(pair, frame_bytes, 0, step);
}

int
ale_rx_pair_select_next(struct ale_rx_page_pair *pair)
{
    uint32_t next;

    if (!ale_rx_pair_valid(pair))
        return EINVAL;
    if (!pair->pages[pair->active].finished)
        return EBUSY;
    next = (pair->active + 1U) % ALE_PLAN_RX_PAGES;
    if (pair->pages[next].finished)
        return ENOSPC;

    /* This selects only the next logical label, not a hardware page.
     * The caller must qualify eventual device ownership separately.
     */
    pair->active = next;
    return 0;
}

int
ale_rx_pair_reinit_inactive(struct ale_rx_page_pair *pair, uint32_t page)
{
    /* Reset CPU metadata only after an independent caller has finished
     * bookkeeping. No backing storage, memory or ownership is touched.
     */
    if (!ale_rx_pair_valid(pair) || page >= ALE_PLAN_RX_PAGES)
        return EINVAL;
    if (page == pair->active || !pair->pages[page].finished)
        return EBUSY;

    return ale_rx_page_cursor_init(page, &pair->pages[page]);
}
