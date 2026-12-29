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

#include <errno.h>
#include "ale_dma_backing.h"

static int
ops_valid(const struct ale_dma_backing_ops *ops)
{
    return ops != NULL && ops->reserve && ops->verify && ops->zero_sync && ops->release;
}

static int
same_backend(const struct ale_dma_backing *b, const struct ale_dma_backing_ops *ops)
{
    return ops_valid(ops) && b->ops == ops && b->cookie == ops->cookie;
}

static int
sizes(uint32_t entries, uint32_t visible[ALE_DMA_REGIONS], uint32_t rounded[ALE_DMA_REGIONS])
{
    struct ale_queue_plan g;
    uint32_t i;
    if (ale_queue_plan_make(entries, &g) != 0)
        return EINVAL;
    visible[ALE_DMA_TX_RING] = g.tx_ring_bytes;
    visible[ALE_DMA_RX_PAGE0] = visible[ALE_DMA_RX_PAGE1] = g.rx_backing_bytes;
    visible[ALE_DMA_TX_CMB] = visible[ALE_DMA_RX_CMB0] = visible[ALE_DMA_RX_CMB1] = g.cmb_bytes;
    for (i = 0; i < ALE_DMA_REGIONS; ++i) {
        if (!visible[i] || visible[i] > UINT32_MAX - (ALE_DMA_PLAN_ALLOC_ALIGN - 1U))
            return EINVAL;
        rounded[i] = (visible[i] + ALE_DMA_PLAN_ALLOC_ALIGN - 1U) & ~(ALE_DMA_PLAN_ALLOC_ALIGN - 1U);
    }
    return 0;
}

static int
valid_bar(uint32_t base, uint32_t bytes)
{
    return base != 0 && bytes >= ALE_DMA_PLAN_MMIO_MIN && bytes - 1U <= UINT32_MAX - base;
}

static int
span_valid(const struct ale_dma_backing *b, uint32_t i, uint32_t bytes)
{
    const struct ale_dma_allocation *a = &b->allocation[i];
    uint64_t end, bar_end;
    uint32_t j;
    if (!a->token || !a->address || a->address > UINT32_MAX ||
        (a->address & (ALE_DMA_PLAN_ALLOC_ALIGN - 1U)) || a->bytes != bytes ||
        a->bytes - 1U > UINT32_MAX - a->address)
        return 0;
    end = a->address + a->bytes - 1U;
    bar_end = (uint64_t)b->bar_base + b->bar_bytes - 1U;
    if (a->address <= bar_end && b->bar_base <= end)
        return 0;
    for (j = 0; j < i; ++j) {
        const struct ale_dma_allocation *p = &b->allocation[j];
        if (p->token == a->token || (a->address < p->address + p->bytes && p->address <= end))
            return 0;
    }
    return 1;
}

static int
verify_prefix(const struct ale_dma_backing *b, const struct ale_dma_backing_ops *ops)
{
    uint32_t v[ALE_DMA_REGIONS], r[ALE_DMA_REGIONS], i;
    if (!same_backend(b, ops) || !b->generation || !valid_bar(b->bar_base, b->bar_bytes) ||
        b->count > ALE_DMA_REGIONS || b->initialized > b->count || sizes(b->entries, v, r) != 0)
        return EINVAL;
    for (i = 0; i < b->count; ++i)
        if (!span_valid(b, i, r[i]) || ops->verify(ops->cookie, b->generation, &b->allocation[i]) != 0)
            return EIO;
    return 0;
}

int
ale_dma_backing_release(struct ale_dma_backing *b, const struct ale_dma_backing_ops *ops)
{
    if (b == NULL || !same_backend(b, ops) ||
        (b->state != ALE_DMA_BACKING_READY && b->state != ALE_DMA_BACKING_DIRTY))
        return EINVAL;
    b->state = ALE_DMA_BACKING_DIRTY;
    while (b->count) {
        uint32_t i;
        /* Never release when identity, range or ownership is uncertain. */
        if (verify_prefix(b, ops) != 0)
            return EIO;
        i = b->count - 1U;
        if (ops->release(ops->cookie, b->generation, &b->allocation[i]) != 0)
            return EIO;
        b->allocation[i] = (struct ale_dma_allocation){0};
        b->layout.region[i] = (struct ale_dma_region){0};
        --b->count;
        if (b->initialized > b->count)
            b->initialized = b->count;
    }
    *b = (struct ale_dma_backing){0};
    return 0;
}

int
ale_dma_backing_acquire(struct ale_dma_backing *b, const struct ale_dma_backing_ops *ops,
    uint64_t generation, uint32_t entries, uint32_t bar_base, uint32_t bar_bytes)
{
    uint32_t v[ALE_DMA_REGIONS], r[ALE_DMA_REGIONS], i;
    if (b == NULL || b->state != ALE_DMA_BACKING_EMPTY || b->count || b->initialized ||
        !ops_valid(ops) || !generation || !valid_bar(bar_base, bar_bytes) || sizes(entries, v, r) != 0)
        return EINVAL;
    *b = (struct ale_dma_backing){0};
    b->state = ALE_DMA_BACKING_DIRTY;
    b->generation = generation;
    b->entries = entries;
    b->bar_base = bar_base;
    b->bar_bytes = bar_bytes;
    b->ops = ops;
    b->cookie = ops->cookie;
    b->layout.address_bits = 32;
    for (i = 0; i < ALE_DMA_REGIONS; ++i) {
        struct ale_dma_allocation *a = &b->allocation[i];
        struct ale_dma_region *region = &b->layout.region[i];
        if (ops->reserve(ops->cookie, generation, r[i], a) != 0) {
            if (a->token || a->address || a->bytes) {
                ++b->count;
                b->state = ALE_DMA_BACKING_CONFLICT;
                return EIO;
            }
            goto unwind;
        }
        ++b->count;
        if (!span_valid(b, i, r[i])) {
            b->state = ALE_DMA_BACKING_CONFLICT;
            return EIO;
        }
        if (verify_prefix(b, ops) != 0 || ops->zero_sync(ops->cookie, generation, a) != 0 ||
            verify_prefix(b, ops) != 0)
            goto unwind;
        *region = (struct ale_dma_region){a->address, a->token, generation, v[i], 1, ALE_DMA_REGION_REQUIRED};
        ++b->initialized;
    }
    b->state = ALE_DMA_BACKING_READY;
    return 0;
unwind:
    (void)ale_dma_backing_release(b, ops);
    return EIO;
}

int
ale_dma_backing_export(struct ale_dma_backing *b, const struct ale_dma_backing_ops *ops,
    struct ale_dma_layout *out)
{
    uint32_t v[ALE_DMA_REGIONS], r[ALE_DMA_REGIONS], i;
    if (!b || !out || b->state != ALE_DMA_BACKING_READY || b->count != ALE_DMA_REGIONS ||
        b->initialized != ALE_DMA_REGIONS || verify_prefix(b, ops) != 0 ||
        sizes(b->entries, v, r) != 0 || b->layout.address_bits != 32)
        return EINVAL;
    for (i = 0; i < ALE_DMA_REGIONS; ++i) {
        const struct ale_dma_region *p = &b->layout.region[i];
        if (p->address != b->allocation[i].address || p->lease_id != b->allocation[i].token ||
            p->generation != b->generation || p->bytes != v[i] || p->segments != 1 ||
            p->evidence != ALE_DMA_REGION_REQUIRED)
            return EINVAL;
    }
    b->state = ALE_DMA_BACKING_RETAINED;
    *out = b->layout;
    return 0;
}
