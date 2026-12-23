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
        (queue->packets != 0 || queue->cursor.pending == 0);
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

int
ale_tx_packets_peek(const struct ale_tx_packets *queue, uint32_t *slots)
{
    uint32_t count, remaining;

    if (slots == NULL || !valid_packets(queue))
        return EINVAL;
    if (queue->packets == 0)
        return ENOENT;
    count = queue->slots[queue->first];
    if (count == 0 || count > ALE_PLAN_TX_MAX_SEGMENTS ||
        count > queue->cursor.pending)
        return EINVAL;
    remaining = queue->cursor.pending - count;
    if (remaining < queue->packets - 1U ||
        remaining > (queue->packets - 1U) * ALE_PLAN_TX_MAX_SEGMENTS)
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
ale_rx_record_plan_make(uint32_t offset, uint32_t frame_bytes,
    struct ale_rx_record_plan *plan)
{
    struct ale_rx_record_plan result;

    /* Only synthetic or independently qualified ordinary non-jumbo frame
     * lengths belong here. In particular this is not a NIC status parser.
     */
    if (plan == NULL || offset >= rx_page_bytes() ||
        offset % ALE_PLAN_RX_ALIGN != 0 ||
        frame_bytes < ALE_PLAN_MIN_FRAME || frame_bytes > ALE_PLAN_MAX_FRAME)
        return EINVAL;

    result.occupied_bytes = round_rx_size(ALE_PLAN_RX_STATUS_BYTES +
        frame_bytes);
    if (result.occupied_bytes > rx_backing_bytes() - offset)
        return EINVAL;

    result.record_offset = offset;
    result.frame_offset = offset + ALE_PLAN_RX_STATUS_BYTES;
    result.frame_bytes = frame_bytes;
    result.frame_no_fcs_bytes = frame_bytes - ALE_PLAN_FCS_BYTES;
    result.next_offset = offset + result.occupied_bytes;
    result.page_end = result.next_offset >= rx_page_bytes();
    *plan = result;
    return 0;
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

int
ale_rx_page_cursor_advance(struct ale_rx_page_cursor *cursor,
    uint32_t frame_bytes, struct ale_rx_record_plan *plan)
{
    struct ale_rx_record_plan result;
    int error;

    if (cursor == NULL || plan == NULL || cursor->page >= ALE_PLAN_RX_PAGES ||
        cursor->next_offset > rx_backing_bytes() ||
        cursor->next_offset % ALE_PLAN_RX_ALIGN != 0 ||
        (cursor->finished != 0 && cursor->finished != 1) ||
        cursor->finished != (cursor->next_offset >= rx_page_bytes()))
        return EINVAL;
    if (cursor->finished)
        return ENOSPC;
    error = ale_rx_record_plan_make(cursor->next_offset, frame_bytes, &result);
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
