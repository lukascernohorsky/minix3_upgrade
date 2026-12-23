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
    result.rx_pages = ALE_PLAN_RX_PAGES;
    result.rx_page_bytes = round_rx_size(ALE_PLAN_MAX_FRAME) *
        ALE_PLAN_RX_FRAMES;
    /* Follow the non-jumbo backing-tail sizing in NetBSD ale_dma_alloc.
     * Hardware page size must still exclude the extra backing tail.
     */
    result.rx_backing_bytes = round_rx_size(result.rx_page_bytes +
        ALE_PLAN_MAX_FRAME);
    result.rx_align = ALE_PLAN_RX_ALIGN;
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
