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

/* Pinned reference as in ale_rx_wire.h; CPU snapshot decoder only. */
#include <errno.h>
#include "ale_rx_wire.h"

static uint32_t
get_le32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
        ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static int
flow_geometry(struct ale_queue_plan *plan)
{
    return ale_queue_plan_make(ALE_PLAN_TX_DEFAULT, plan);
}

static int
valid_flow(const struct ale_rx_flow *flow, const struct ale_queue_plan *plan)
{
    uint32_t i;

    if (flow == NULL || !ale_rx_pair_valid(&flow->pair) ||
        flow->next_ticket == 0 || (flow->pending_valid != 0 && flow->pending_valid != 1))
        return 0;
    if (flow->pages[0].ticket != 0 && flow->pages[0].ticket == flow->pages[1].ticket)
        return 0;
    for (i = 0; i < ALE_PLAN_RX_PAGES; ++i) {
        const struct ale_rx_wire_page *page = &flow->pages[i];
        const struct ale_rx_page_cursor *cursor = &flow->pair.pages[i];
        if (page->ticket >= flow->next_ticket ||
            (page->published != 0 && page->published != 1) ||
            page->producer > plan->rx_backing_bytes)
            return 0;
        if (!page->published) {
            if (page->producer != 0 || cursor->next_offset != 0 || cursor->finished)
                return 0;
        } else if (page->ticket == 0 ||
            (cursor->finished && page->producer > cursor->next_offset) ||
            (cursor->next_offset > page->producer &&
             cursor->next_offset - page->producer >= ALE_PLAN_RX_ALIGN))
            return 0;
    }
    if (flow->pending_valid) {
        i = flow->pair.active;
        if (!flow->pages[i].published || flow->pair.pages[i].finished ||
            flow->pending.ticket != flow->pages[i].ticket ||
            flow->pending.step.page != i ||
            flow->pending.sequence != flow->expected_sequence ||
            flow->pending.step.record.record_offset != flow->pair.pages[i].next_offset)
            return 0;
    }
    return 1;
}

int
ale_rx_flow_init(struct ale_rx_flow *flow, uint16_t seq)
{
    struct ale_rx_flow result = {0};
    int error;
    if (flow == NULL)
        return EINVAL;
    error = ale_rx_pair_init(&result.pair);
    if (error != 0)
        return error;
    result.next_ticket = 1;
    result.expected_sequence = seq;
    *flow = result;
    return 0;
}

int
ale_rx_flow_reset_verified(struct ale_rx_flow *flow, uint16_t seq)
{
    struct ale_queue_plan plan;
    struct ale_rx_flow result;
    int error;
    if (flow_geometry(&plan) || !valid_flow(flow, &plan))
        return EINVAL;
    error = ale_rx_flow_init(&result, seq);
    if (error != 0)
        return error;
    /* Preserve tickets across independently confirmed controller reset;
     * old copies must not match newly prepared pages. No hardware reset. */
    result.next_ticket = flow->next_ticket;
    *flow = result;
    return 0;
}

int
ale_rx_flow_prepare_page(struct ale_rx_flow *flow, uint32_t page, uint64_t *ticket)
{
    struct ale_queue_plan plan;
    if (flow_geometry(&plan) || !valid_flow(flow, &plan) || ticket == NULL ||
        page >= ALE_PLAN_RX_PAGES || flow->pages[page].ticket != 0)
        return EINVAL;
    if (flow->next_ticket == UINT64_MAX)
        return EOVERFLOW;
    flow->pages[page].ticket = flow->next_ticket++;
    *ticket = flow->pages[page].ticket;
    return 0;
}

int
ale_rx_flow_publish_verified(struct ale_rx_flow *flow, uint32_t page, uint64_t ticket)
{
    struct ale_queue_plan plan;
    if (flow_geometry(&plan) || !valid_flow(flow, &plan) || page >= ALE_PLAN_RX_PAGES ||
        ticket == 0 || flow->pages[page].ticket != ticket || flow->pages[page].published)
        return EINVAL;
    /* Independent bus binder must establish actual ownership/publication. */
    flow->pages[page].published = 1;
    return 0;
}

static enum ale_rx_wire_disposition
classify(uint32_t flags)
{
    /* NetBSD rejects physical receive errors but leaves checksum and
     * protocol-length mismatches to software. Fail closed even if a fatal
     * bit is unexpectedly present without the generic error summary. */
    if (flags & ALE_RX_WIRE_FATAL)
        return ALE_RX_WIRE_DROP_LINK_ERROR;
    /* No hardware VLAN stripping/tag reconstruction in this profile. */
    if (flags & ALE_RX_WIRE_VLAN)
        return ALE_RX_WIRE_DROP_VLAN_METADATA;
    if ((flags & ALE_RX_WIRE_ERROR) && !(flags & ALE_RX_WIRE_SOFT_ERROR))
        return ALE_RX_WIRE_DROP_UNKNOWN_ERROR;
    return ALE_RX_WIRE_DELIVER;
}

int
ale_rx_flow_peek(struct ale_rx_flow *flow, uint32_t page, uint64_t ticket,
    const uint8_t *snapshot, size_t bytes, const uint8_t *cmb, size_t cmb_bytes,
    struct ale_rx_wire_record *record)
{
    struct ale_queue_plan plan;
    struct ale_rx_page_pair trial;
    struct ale_rx_wire_record result = {0};
    uint32_t producer, offset, length, word, raw_end;
    int error;

    if (flow_geometry(&plan) || !valid_flow(flow, &plan) || record == NULL ||
        snapshot == NULL || cmb == NULL || cmb_bytes != ALE_PLAN_CMB_BYTES ||
        bytes > plan.rx_backing_bytes || page >= ALE_PLAN_RX_PAGES ||
        page != flow->pair.active || ticket == 0 || ticket != flow->pages[page].ticket ||
        !flow->pages[page].published)
        return EINVAL;
    if (flow->pending_valid)
        return EBUSY;
    if (flow->pair.pages[page].finished)
        return ENOSPC;
    producer = get_le32(cmb);
    if (producer > plan.rx_backing_bytes || producer < flow->pages[page].producer)
        return EIO;
    if (producer > bytes)
        return EAGAIN; /* snapshot lacks independently observed bytes */
    offset = flow->pair.pages[page].next_offset;
    if (producer <= offset || producer - offset < ALE_PLAN_RX_STATUS_BYTES) {
        flow->pages[page].producer = producer;
        return EAGAIN;
    }
    /* The complete 16-byte status is within the qualified CPU snapshot. */
    result.sequence = (uint16_t)get_le32(snapshot + offset);
    word = get_le32(snapshot + offset + 4);
    length = (word & ALE_RX_WIRE_LEN_MASK) >> ALE_RX_WIRE_LEN_SHIFT;
    result.checksum_raw = (uint16_t)word;
    result.flags = get_le32(snapshot + offset + 8);
    result.vlan_raw = (uint16_t)(get_le32(snapshot + offset + 12) >> 16);
    result.disposition = classify(result.flags);
    if (result.sequence != flow->expected_sequence || length > ALE_PLAN_MAX_FRAME ||
        (length < ALE_PLAN_MIN_FRAME && !(result.flags & ALE_RX_WIRE_FATAL)))
        return EIO;
    /* Shared cursor rules account for the status header and alignment;
     * known discarded runts can occupy less than a valid Ethernet frame. */
    trial = flow->pair;
    error = ale_rx_pair_advance_qualified(&trial, length,
        result.disposition != ALE_RX_WIRE_DELIVER, &result.step);
    if (error != 0)
        return EIO;
    raw_end = result.step.record.frame_offset + length;
    if (raw_end > producer) {
        flow->pages[page].producer = producer;
        return EAGAIN;
    }
    /* Producer denotes byte extent; alignment padding need not be data.
     * No additional record may follow one reaching nominal page end. */
    if (result.step.record.page_end && producer > result.step.record.next_offset)
        return EIO;
    result.ticket = ticket;
    flow->pages[page].producer = producer;
    flow->pending = result;
    flow->pending_valid = 1;
    *record = result;
    return 0;
}

static int
same_plan(const struct ale_rx_record_plan *a, const struct ale_rx_record_plan *b)
{
    return a->record_offset == b->record_offset && a->frame_offset == b->frame_offset &&
        a->frame_bytes == b->frame_bytes && a->frame_no_fcs_bytes == b->frame_no_fcs_bytes &&
        a->occupied_bytes == b->occupied_bytes && a->next_offset == b->next_offset &&
        a->page_end == b->page_end;
}

int
ale_rx_flow_retire(struct ale_rx_flow *flow, const struct ale_rx_wire_record *record)
{
    struct ale_queue_plan plan;
    struct ale_rx_page_pair trial;
    struct ale_rx_pair_step step;
    const struct ale_rx_wire_record *pending;
    int error;
    if (flow_geometry(&plan) || !valid_flow(flow, &plan) || record == NULL || !flow->pending_valid)
        return EINVAL;
    pending = &flow->pending;
    if (record->ticket != pending->ticket || record->step.page != pending->step.page ||
        record->sequence != pending->sequence || record->flags != pending->flags ||
        record->checksum_raw != pending->checksum_raw || record->vlan_raw != pending->vlan_raw ||
        record->disposition != pending->disposition || !same_plan(&record->step.record, &pending->step.record))
        return EINVAL;
    if (pending->disposition != classify(pending->flags) ||
        (pending->step.record.frame_bytes < ALE_PLAN_MIN_FRAME &&
         !(pending->flags & ALE_RX_WIRE_FATAL)))
        return EINVAL;
    trial = flow->pair;
    error = ale_rx_pair_advance_qualified(&trial, pending->step.record.frame_bytes,
        pending->disposition != ALE_RX_WIRE_DELIVER, &step);
    if (error != 0 || !same_plan(&step.record, &pending->step.record) ||
        step.record.frame_offset + step.record.frame_bytes > flow->pages[step.page].producer ||
        (step.record.page_end && flow->pages[step.page].producer > step.record.next_offset))
        return EINVAL;
    flow->pair = trial;
    flow->expected_sequence = (uint16_t)(flow->expected_sequence + 1U);
    flow->pending_valid = 0;
    return 0;
}

int
ale_rx_flow_select_next(struct ale_rx_flow *flow)
{
    struct ale_queue_plan plan;
    uint32_t next;
    if (flow_geometry(&plan) || !valid_flow(flow, &plan))
        return EINVAL;
    if (flow->pending_valid || !flow->pair.pages[flow->pair.active].finished)
        return EBUSY;
    next = (flow->pair.active + 1U) % ALE_PLAN_RX_PAGES;
    if (!flow->pages[next].published)
        return ENOSPC;
    return ale_rx_pair_select_next(&flow->pair);
}

int
ale_rx_flow_recycle_verified(struct ale_rx_flow *flow, uint32_t page,
    uint64_t old_ticket, uint64_t *new_ticket)
{
    struct ale_queue_plan plan;
    int error;
    if (flow_geometry(&plan) || !valid_flow(flow, &plan) || new_ticket == NULL ||
        page >= ALE_PLAN_RX_PAGES || !flow->pages[page].published ||
        old_ticket == 0 || old_ticket != flow->pages[page].ticket)
        return EINVAL;
    if (flow->next_ticket == UINT64_MAX)
        return EOVERFLOW;
    /* Existing logical rule requires exhausted and inactive page. Caller
     * separately confirms ownership/lifetime before this bookkeeping reset. */
    error = ale_rx_pair_reinit_inactive(&flow->pair, page);
    if (error != 0)
        return error;
    flow->pages[page].published = 0;
    flow->pages[page].producer = 0;
    flow->pages[page].ticket = flow->next_ticket++;
    *new_ticket = flow->pages[page].ticket;
    return 0;
}
