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

/* Dormant bus integration: no real MMIO implementation or activation. */
#include <errno.h>
#include "ale_probe.h"
#include "ale_dma_prepare.h"

/* Exact safe 32-bit layout subset in the pinned ale_init order. Two
 * page-valid bytes and DMA_BLOCK_LOAD are deliberately absent. */
static const uint32_t layout_offsets[ALE_DMA_PREPARE_STEPS] = {
    0x1540U, 0x154cU, 0x155cU, 0x1544U, 0x1548U,
    0x1840U, 0x1820U, 0x1824U, 0x1558U
};

static int
context_valid(const struct ale_dma_prepare_context *c)
{
    return c != NULL && ale_dma_plan_matches(c->layout, c->precondition,
        c->tx, c->rx, c->plan) == 0;
}

static int
io_valid(const struct ale_dma_prepare_io *io)
{
    return io != NULL && io->read32 != NULL && io->write32 != NULL &&
        io->read_pci_command16 != NULL && io->verify_interrupts_inactive != NULL;
}

static int
same_subset(const struct ale_dma_prepare_subset *a, const struct ale_dma_prepare_subset *b)
{
    unsigned int i;
    if (a == NULL || b == NULL || a->count != ALE_DMA_PREPARE_STEPS ||
        b->count != ALE_DMA_PREPARE_STEPS)
        return 0;
    for (i = 0; i < ALE_DMA_PREPARE_STEPS; ++i) {
        if (a->step[i].offset != layout_offsets[i] || a->step[i].offset != b->step[i].offset ||
            a->step[i].value != b->step[i].value || a->step[i].width != 4 ||
            b->step[i].width != 4 || a->step[i].kind != ALE_DMA_PLAN_LAYOUT32 ||
            b->step[i].kind != ALE_DMA_PLAN_LAYOUT32)
            return 0;
    }
    return 1;
}

int
ale_dma_prepare_make_subset(const struct ale_dma_prepare_context *c,
    struct ale_dma_prepare_subset *out)
{
    struct ale_dma_prepare_subset result = {0};
    const struct ale_dma_plan_step *p;
    unsigned int i, deferred = 0;
    if (out == NULL || !context_valid(c))
        return EINVAL;
    for (i = 0; i < c->plan->count; ++i) {
        p = &c->plan->step[i];
        if (p->kind == ALE_DMA_PLAN_DEFERRED_PAGE_VALID8 ||
            p->kind == ALE_DMA_PLAN_DEFERRED_LOAD32) {
            /* Exact full plan has already been recomputed; these records
             * cannot enter the executable subset under any conditions. */
            deferred++;
            continue;
        }
        if (result.count >= ALE_DMA_PREPARE_STEPS || p->kind != ALE_DMA_PLAN_LAYOUT32 ||
            p->width != 4 || p->offset != layout_offsets[result.count])
            return EINVAL;
        result.step[result.count++] = *p;
    }
    if (result.count != ALE_DMA_PREPARE_STEPS || deferred != 3)
        return EINVAL;
    *out = result;
    return 0;
}

/* Revalidate actual stop-field readbacks with the same plan inputs. This
 * check does not issue corrective writes. If anything is uncertain, it
 * leaves recovery to independently verified quiescence/reset/ownership. */
static int
check_live(const struct ale_dma_prepare_context *c, const struct ale_dma_prepare_io *io,
    const struct ale_dma_register_plan *source)
{
    struct ale_dma_precondition live;
    uint16_t command_after;
    if (!context_valid(c) || ale_dma_plan_matches(c->layout, c->precondition, c->tx, c->rx, source) != 0)
        return EINVAL;
    live = *c->precondition;
    if (io->read_pci_command16(io->cookie, &live.pci_command) != 0 ||
        io->verify_interrupts_inactive(io->cookie) != 0 ||
        io->read32(io->cookie, ALE_MASTER_CFG, &live.master_cfg) != 0 ||
        io->read32(io->cookie, ALE_INTR_MASK, &live.intr_mask) != 0 ||
        io->read32(io->cookie, ALE_IDLE_STATUS, &live.idle_status) != 0 ||
        io->read32(io->cookie, ALE_TXQ_CFG, &live.txq_cfg) != 0 ||
        io->read32(io->cookie, ALE_RXQ_CFG, &live.rxq_cfg) != 0 ||
        io->read32(io->cookie, ALE_DMA_CFG, &live.dma_cfg) != 0 ||
        io->read32(io->cookie, ALE_MAC_CFG, &live.mac_cfg) != 0 ||
        io->read_pci_command16(io->cookie, &command_after) != 0 ||
        command_after != live.pci_command || io->verify_interrupts_inactive(io->cookie) != 0)
        return EIO;
    if (ale_dma_plan_matches(c->layout, &live, c->tx, c->rx, source) != 0)
        return EIO;
    return 0;
}

static int
read_layout(const struct ale_dma_prepare_io *io, uint32_t offset, uint32_t *value)
{
    /* Conservative exact readback requirement. A floating/all-ones read
     * is ambiguous, not evidence that a baseline or write is established. */
    if (io->read32(io->cookie, offset, value) != 0 || *value == UINT32_MAX)
        return EIO;
    return 0;
}

/* The only write helper. Offsets and width are fixed by the exact subset;
 * this also independently checks before touching a callback. */
static int
write_layout(const struct ale_dma_prepare_io *io, unsigned int i, uint32_t offset,
    uint32_t value)
{
    uint32_t observed;
    if (i >= ALE_DMA_PREPARE_STEPS || offset != layout_offsets[i])
        return EINVAL;
    if (io->write32(io->cookie, offset, value) != 0 ||
        read_layout(io, offset, &observed) != 0 || observed != value)
        return EIO;
    return 0;
}

/* Final whole-prefix verification catches a late register alias/change
 * that happened after an earlier immediate readback. */
static int
verify_prefix(const struct ale_dma_prepare_context *c,
    const struct ale_dma_prepare_io *io, const struct ale_dma_prepare_journal *j,
    unsigned int count, int restoring, uint32_t *bad_offset)
{
    unsigned int i;
    uint32_t value;
    int error;
    *bad_offset = UINT32_MAX; /* control-state failure, no layout register */
    if (count > ALE_DMA_PREPARE_STEPS)
        return EINVAL;
    error = check_live(c, io, &j->source);
    if (error != 0)
        return error;
    for (i = 0; i < count; ++i) {
        error = read_layout(io, layout_offsets[i], &value);
        if (error != 0 || value != (restoring ? j->before[i] : j->subset.step[i].value)) {
            *bad_offset = layout_offsets[i];
            return EIO;
        }
    }
    return check_live(c, io, &j->source);
}

static int
restore_remaining(const struct ale_dma_prepare_context *c,
    const struct ale_dma_prepare_io *io, struct ale_dma_prepare_journal *j)
{
    unsigned int i;
    int error;
    j->state = ALE_DMA_PREPARE_DIRTY;
    while (j->remaining != 0) {
        i = j->remaining - 1U;
        j->restore_offset = layout_offsets[i];
        error = check_live(c, io, &j->source);
        if (error == 0)
            error = write_layout(io, i, layout_offsets[i], j->before[i]);
        if (error == 0)
            error = check_live(c, io, &j->source);
        if (error != 0) {
            /* A partially attempted restore may have reached hardware.
             * Keep it in the journal until exact readback and quiescence. */
            j->restore_error = error;
            return error;
        }
        j->remaining--;
    }
    error = verify_prefix(c, io, j, j->attempted, 1, &j->restore_offset);
    if (error != 0) {
        /* No whole-prefix readback proof: keep every attempted field for
         * a future independently qualified retry. */
        j->remaining = j->attempted;
        j->restore_error = error;
        return error;
    }
    j->restore_error = 0;
    j->state = ALE_DMA_PREPARE_RESTORED;
    return 0;
}

int
ale_dma_prepare_apply(const struct ale_dma_prepare_context *c,
    const struct ale_dma_prepare_subset *subset, const struct ale_dma_prepare_io *io,
    struct ale_dma_prepare_journal *j)
{
    struct ale_dma_prepare_journal initial = {0};
    struct ale_dma_prepare_subset expected;
    uint32_t value;
    unsigned int i;
    int error;
    if (!io_valid(io) || j == NULL || j->remaining != 0 ||
        (j->state != ALE_DMA_PREPARE_EMPTY && j->state != ALE_DMA_PREPARE_RESTORED) ||
        ale_dma_prepare_make_subset(c, &expected) != 0 || !same_subset(subset, &expected))
        return EINVAL;
    initial.source = *c->plan;
    initial.subset = expected;
    error = check_live(c, io, &initial.source);
    if (error != 0)
        return error;
    /* Capture all baseline fields before the first attempted write. */
    for (i = 0; i < ALE_DMA_PREPARE_STEPS; ++i) {
        error = read_layout(io, layout_offsets[i], &initial.before[i]);
        if (error != 0)
            return error;
    }
    for (i = 0; i < ALE_DMA_PREPARE_STEPS; ++i) {
        error = check_live(c, io, &initial.source);
        if (error == 0)
            error = read_layout(io, layout_offsets[i], &value);
        if (error == 0 && value != initial.before[i])
            error = EBUSY; /* unexpected competing layout writer */
        if (error != 0) {
            if (i == 0)
                return error; /* journal unchanged, no writes attempted */
            break;
        }
        if (i == 0)
            *j = initial;
        /* Record the attempted prefix before calling the bus writer. */
        j->state = ALE_DMA_PREPARE_DIRTY;
        j->attempted = j->remaining = i + 1U;
        error = write_layout(io, i, layout_offsets[i], expected.step[i].value);
        if (error == 0)
            error = check_live(c, io, &j->source);
        if (error != 0)
            break;
    }
    if (error != 0)
        j->failed_offset = layout_offsets[i];
    else
        error = verify_prefix(c, io, j, j->attempted, 0, &j->failed_offset);
    if (error != 0) {
        j->cause = error;
        if (error == EBUSY) {
            /* A competing layout writer invalidates exclusive access.
             * Do not overwrite any more registers, even for rollback. */
            j->state = ALE_DMA_PREPARE_CONFLICT;
            j->restore_offset = j->failed_offset;
            j->restore_error = EBUSY;
        } else
            (void)restore_remaining(c, io, j);
        return error;
    }
    j->state = ALE_DMA_PREPARE_APPLIED;
    return 0;
}

int
ale_dma_prepare_restore(const struct ale_dma_prepare_context *c,
    const struct ale_dma_prepare_io *io, struct ale_dma_prepare_journal *j)
{
    struct ale_dma_prepare_subset expected;
    unsigned int i;
    uint32_t value;
    int error;
    if (!io_valid(io) || j == NULL || j->remaining == 0 || j->attempted > ALE_DMA_PREPARE_STEPS || j->remaining > j->attempted ||
        (j->state != ALE_DMA_PREPARE_APPLIED && j->state != ALE_DMA_PREPARE_DIRTY) ||
        (j->state == ALE_DMA_PREPARE_APPLIED && (j->remaining != ALE_DMA_PREPARE_STEPS ||
         j->attempted != ALE_DMA_PREPARE_STEPS)) ||
        ale_dma_prepare_make_subset(c, &expected) != 0 || !same_subset(&j->subset, &expected) ||
        ale_dma_plan_matches(c->layout, c->precondition, c->tx, c->rx, &j->source) != 0)
        return EINVAL;
    for (i = 0; i < j->attempted; ++i)
        if (j->before[i] == UINT32_MAX)
            return EINVAL;
    if (j->state == ALE_DMA_PREPARE_APPLIED) {
        error = check_live(c, io, &j->source);
        if (error != 0)
            return error;
        /* An externally changed applied layout cannot safely be restored
         * by a stale journal. Preserve conflict for independent reset. */
        for (i = 0; i < ALE_DMA_PREPARE_STEPS; ++i) {
            error = read_layout(io, layout_offsets[i], &value);
            if (error != 0)
                return error;
            if (value != expected.step[i].value) {
                j->state = ALE_DMA_PREPARE_CONFLICT;
                j->restore_offset = layout_offsets[i];
                j->restore_error = EBUSY;
                return EBUSY;
            }
        }
    }
    return restore_remaining(c, io, j);
}
