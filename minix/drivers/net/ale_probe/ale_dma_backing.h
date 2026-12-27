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

/* Six DMA-visible regions from NetBSD if_ale.c v1.44 at
 * 654655e59c0a07a220db08a3e12954e2dd33b064. Dormant software lifetime;
 * neither allocation nor DMA callbacks are bound to hardware. */
#ifndef MINIX_ALE_DMA_BACKING_H
#define MINIX_ALE_DMA_BACKING_H
#include "ale_dma_plan.h"

struct ale_dma_allocation {
    uint64_t address, token;
    uint32_t bytes; /* full page-rounded allocated extent */
};

/* Backend contract: reserve failure retains nothing and leaves output zero;
 * verify checks exact token, span, epoch and CPU-exclusive pinned ownership;
 * zero_sync clears ALL rounded bytes and independently establishes pre-sync;
 * release failure retains the exact allocation; release success consumes it.
 * These are NOT implemented by alloc_contig/free_contig alone. Calls are
 * serialized; no other thread may expose or alter an allocation. */
struct ale_dma_backing_ops {
    void *cookie;
    int (*reserve)(void *, uint64_t, uint32_t, struct ale_dma_allocation *);
    int (*verify)(void *, uint64_t, const struct ale_dma_allocation *);
    int (*zero_sync)(void *, uint64_t, const struct ale_dma_allocation *);
    int (*release)(void *, uint64_t, const struct ale_dma_allocation *);
};

enum ale_dma_backing_state {
    ALE_DMA_BACKING_EMPTY, ALE_DMA_BACKING_DIRTY, ALE_DMA_BACKING_READY,
    ALE_DMA_BACKING_RETAINED, ALE_DMA_BACKING_CONFLICT
};

/* Zero-initialized, private serialized journal. Never use raw fields as
 * hardware addresses. Once layout is exported, release is permanently
 * prohibited here, even if a later layout-register rollback succeeds. */
struct ale_dma_backing {
    enum ale_dma_backing_state state;
    uint64_t generation;
    uint32_t bar_base, bar_bytes, entries, count, initialized;
    const struct ale_dma_backing_ops *ops;
    void *cookie;
    struct ale_dma_allocation allocation[ALE_DMA_REGIONS];
    struct ale_dma_layout layout;
};

int ale_dma_backing_acquire(struct ale_dma_backing *, const struct ale_dma_backing_ops *,
    uint64_t, uint32_t, uint32_t, uint32_t);
int ale_dma_backing_release(struct ale_dma_backing *, const struct ale_dma_backing_ops *);
/* Export consumes READY and marks RETAINED before copying addresses. No
 * current backend establishes a release certificate after exposure. */
int ale_dma_backing_export(struct ale_dma_backing *, const struct ale_dma_backing_ops *,
    struct ale_dma_layout *);
#endif
