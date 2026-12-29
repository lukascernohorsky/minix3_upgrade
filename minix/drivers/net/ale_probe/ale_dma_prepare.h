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

/* Safe layout-register subset from NetBSD if_alereg.h v1.4 and if_ale.c
 * v1.44 at 654655e59c0a07a220db08a3e12954e2dd33b064. Dormant bus layer:
 * no production hardware callbacks are connected. Reference uses 32-bit
 * writes for layout; exact readback is a conservative qualification gate,
 * not a claim that NetBSD established readable layout registers.
 */
#ifndef MINIX_ALE_DMA_PREPARE_H
#define MINIX_ALE_DMA_PREPARE_H
#include "ale_dma_plan.h"

#define ALE_DMA_PREPARE_STEPS 9U

struct ale_dma_prepare_context {
    const struct ale_dma_layout *layout;
    const struct ale_dma_precondition *precondition;
    const struct ale_tx_flow *tx;
    const struct ale_rx_flow *rx;
    const struct ale_dma_register_plan *plan;
};

/* Only 32-bit layout writes are accepted; deferred operations are never
 * executable. No raw address pointer or write8/write16 callback exists. */
struct ale_dma_prepare_subset {
    uint32_t count;
    struct ale_dma_plan_step step[ALE_DMA_PREPARE_STEPS];
};

/* All callbacks return zero on success, otherwise failure. Readers must
 * not change device state. Caller provides serialized exclusive access
 * and independently verified reset/lease/ownership/MSI state. Only the
 * inert test supplies these callbacks today. */
struct ale_dma_prepare_io {
    void *cookie;
    int (*read32)(void *, uint32_t, uint32_t *);
    int (*write32)(void *, uint32_t, uint32_t);
    int (*read_pci_command16)(void *, uint16_t *);
    int (*verify_interrupts_inactive)(void *);
};

enum ale_dma_prepare_state {
    ALE_DMA_PREPARE_EMPTY,
    ALE_DMA_PREPARE_APPLIED,
    ALE_DMA_PREPARE_DIRTY,
    ALE_DMA_PREPARE_RESTORED,
    ALE_DMA_PREPARE_CONFLICT
};

/* Fresh journal storage is zero-initialized. Attempted writes are recorded
 * BEFORE calling write32, including failed writes that may have reached
 * hardware. A dirty/conflicted journal is not discardable or reusable
 * solely on the basis of this software state. */
struct ale_dma_prepare_journal {
    enum ale_dma_prepare_state state;
    struct ale_dma_register_plan source;
    struct ale_dma_prepare_subset subset;
    uint32_t before[ALE_DMA_PREPARE_STEPS];
    uint32_t attempted, remaining; /* original and not-yet-verified restored prefix */
    uint32_t failed_offset, restore_offset;
    int cause, restore_error;
};

int ale_dma_prepare_make_subset(const struct ale_dma_prepare_context *,
    struct ale_dma_prepare_subset *);
/* Captures baseline, verifies each layout write, attempts immediate reverse
 * rollback on failure, and preserves uncertain journal for cleanup.
 * APPLIED means layout fields read back correctly, never DMA readiness. */
int ale_dma_prepare_apply(const struct ale_dma_prepare_context *,
    const struct ale_dma_prepare_subset *, const struct ale_dma_prepare_io *,
    struct ale_dma_prepare_journal *);
/* Restore an applied/dirty journal in the SAME independently verified
 * reset and ownership context. Stops on uncertain quiescence/readback;
 * a conflicting externally changed applied layout needs independent reset. */
int ale_dma_prepare_restore(const struct ale_dma_prepare_context *,
    const struct ale_dma_prepare_io *, struct ale_dma_prepare_journal *);
#endif
