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

/* Inert register planning only. Pinned reference as in ale_dma_plan.h. */
#include <errno.h>
#include "ale_probe.h"
#include "ale_dma_plan.h"

#define ALE_TPD_ADDR_HI 0x1540U
#define ALE_TPD_ADDR_LO 0x154cU
#define ALE_TPD_CNT 0x155cU
#define ALE_RXF0_PAGE0_ADDR_LO 0x1544U
#define ALE_RXF0_PAGE1_ADDR_LO 0x1548U
#define ALE_TX_CMB_ADDR_LO 0x1840U
#define ALE_RXF0_CMB0_ADDR_LO 0x1820U
#define ALE_RXF0_CMB1_ADDR_LO 0x1824U
#define ALE_RXF0_PAGE0 0x15f4U
#define ALE_RXF0_PAGE1 0x15f5U
#define ALE_RXF_PAGE_SIZE 0x1558U
#define ALE_DMA_BLOCK 0x1534U
#define RXF_VALID 0x01U
#define DMA_BLOCK_LOAD 0x00000001U
#define TPD_CNT_MASK 0x03ffU

static int
precondition_valid(const struct ale_dma_precondition *p)
{
    if (p == NULL || p->generation == 0 || p->evidence != ALE_DMA_PRE_REQUIRED ||
        !ale_match(p->vendor, p->product, p->class_code, p->subclass) ||
        !ale_bar_valid(p->raw_bar, p->bar_hi, p->bar_base, p->bar_bytes, p->io_space) ||
        p->bar_bytes < ALE_DMA_PLAN_MMIO_MIN)
        return 0;
    if (p->pci_command == UINT16_MAX ||
        (p->pci_command & (ALE_DMA_PLAN_PCI_MEM | ALE_DMA_PLAN_PCI_BME |
        ALE_DMA_PLAN_PCI_INTX_MASK)) != (ALE_DMA_PLAN_PCI_MEM | ALE_DMA_PLAN_PCI_INTX_MASK))
        return 0;
    /* Consistent with ale_quiesce's verified stop fields; unknown all-ones
     * reads and a pending controller reset must never qualify this state. */
    return p->master_cfg != UINT32_MAX && !(p->master_cfg & MASTER_RESET) &&
        p->intr_mask == 0 && p->idle_status == 0 &&
        p->txq_cfg != UINT32_MAX && !(p->txq_cfg & TXQ_CFG_ENB) &&
        p->rxq_cfg != UINT32_MAX && !(p->rxq_cfg & RXQ_CFG_ENB) &&
        p->dma_cfg != UINT32_MAX && !(p->dma_cfg & (DMA_CFG_TXCMB_ENB | DMA_CFG_RXCMB_ENB)) &&
        p->mac_cfg != UINT32_MAX && !(p->mac_cfg & (MAC_CFG_TX_ENB | MAC_CFG_RX_ENB));
}

static int
fresh_flows(const struct ale_tx_flow *tx, const struct ale_rx_flow *rx,
    struct ale_queue_plan *geometry)
{
    uint32_t i, ignored;

    if (tx == NULL || rx == NULL ||
        ale_queue_plan_make(tx->packets.cursor.entries, geometry) != 0 ||
        ale_tx_packets_peek(&tx->packets, &ignored) != ENOENT ||
        tx->packets.cursor.producer != 0 || tx->packets.cursor.consumer != 0 ||
        tx->packets.first != 0 || tx->observed || tx->published_slots || tx->published_packets ||
        tx->next_ticket == 0 || tx->next_ticket == UINT64_MAX || tx->next_ticket != tx->publish_ticket ||
        !ale_rx_pair_valid(&rx->pair) || rx->pair.active != 0 ||
        rx->pending_valid || rx->expected_sequence != 0 || rx->next_ticket == 0 ||
        rx->next_ticket == UINT64_MAX || rx->pages[0].ticket == rx->pages[1].ticket)
        return 0;
    for (i = 0; i < ALE_PLAN_TX_MAX; ++i)
        if (tx->packets.slots[i] != 0)
            return 0;
    for (i = 0; i < ALE_PLAN_RX_PAGES; ++i) {
        if (rx->pair.pages[i].next_offset != 0 || rx->pair.pages[i].finished ||
            rx->pages[i].published || rx->pages[i].producer || rx->pages[i].ticket == 0 ||
            rx->pages[i].ticket >= rx->next_ticket)
            return 0;
    }
    return 1;
}

static int
range_overlap(uint64_t a, uint64_t a_end, uint64_t b, uint64_t b_end)
{
    /* Inclusive last-byte addresses, already checked for overflow. */
    return a <= b_end && b <= a_end;
}

static int
layout_valid(const struct ale_dma_layout *layout,
    const struct ale_dma_precondition *p, const struct ale_queue_plan *g,
    uint32_t *common_high)
{
    uint64_t end[ALE_DMA_REGIONS], bar_end;
    uint32_t expected[ALE_DMA_REGIONS], align[ALE_DMA_REGIONS], hi, i, j;

    if (layout == NULL || (layout->address_bits != 32 && layout->address_bits != 64))
        return 0;
    expected[ALE_DMA_TX_RING] = g->tx_ring_bytes;
    expected[ALE_DMA_RX_PAGE0] = expected[ALE_DMA_RX_PAGE1] = g->rx_backing_bytes;
    expected[ALE_DMA_TX_CMB] = expected[ALE_DMA_RX_CMB0] = expected[ALE_DMA_RX_CMB1] = g->cmb_bytes;
    align[ALE_DMA_TX_RING] = g->tx_align;
    align[ALE_DMA_RX_PAGE0] = align[ALE_DMA_RX_PAGE1] = g->rx_align;
    align[ALE_DMA_TX_CMB] = align[ALE_DMA_RX_CMB0] = align[ALE_DMA_RX_CMB1] = g->cmb_align;
    bar_end = (uint64_t)p->bar_base + p->bar_bytes - 1U;
    hi = (uint32_t)(layout->region[ALE_DMA_TX_RING].address >> 32);
    if (layout->address_bits == 32 && hi != 0)
        return 0;
    for (i = 0; i < ALE_DMA_REGIONS; ++i) {
        const struct ale_dma_region *r = &layout->region[i];
        if (r->address == 0 || r->bytes == 0 || r->bytes != expected[i] ||
            (r->address & (ALE_DMA_PLAN_ALLOC_ALIGN - 1U)) || (r->address & (align[i] - 1U)) ||
            r->address > UINT64_MAX - (r->bytes - 1U) || r->segments != 1 ||
            r->evidence != ALE_DMA_REGION_REQUIRED || r->generation != p->generation ||
            r->lease_id == 0)
            return 0;
        end[i] = r->address + r->bytes - 1U;
        /* All six regions share one high word, and no region may cross
         * its 4 GiB window even when a 64-bit address format is modeled. */
        if ((uint32_t)(r->address >> 32) != hi || (uint32_t)(end[i] >> 32) != hi ||
            range_overlap(r->address, end[i], p->bar_base, bar_end))
            return 0;
        for (j = 0; j < i; ++j) {
            if (r->lease_id == layout->region[j].lease_id ||
                range_overlap(r->address, end[i], layout->region[j].address, end[j]))
                return 0;
        }
    }
    *common_high = hi;
    return 1;
}

static int
step(struct ale_dma_register_plan *out, uint32_t offset, uint32_t value,
    uint8_t width, enum ale_dma_plan_step_kind kind)
{
    struct ale_dma_plan_step *item;
    if (out->count >= ALE_DMA_PLAN_STEPS ||
        (width != 1 && width != 4) || (width == 4 && (offset & 3U)) ||
        (width == 1 && value > UINT8_MAX))
        return EINVAL;
    /* Even an accidentally edited sequence cannot label an activation or
     * other controller operation as an ordinary layout record. */
    switch (kind) {
    case ALE_DMA_PLAN_LAYOUT32:
        if (width != 4)
            return EINVAL;
        switch (offset) {
        case ALE_TPD_ADDR_HI: case ALE_TPD_ADDR_LO: case ALE_TPD_CNT:
        case ALE_RXF0_PAGE0_ADDR_LO: case ALE_RXF0_PAGE1_ADDR_LO:
        case ALE_TX_CMB_ADDR_LO: case ALE_RXF0_CMB0_ADDR_LO:
        case ALE_RXF0_CMB1_ADDR_LO: case ALE_RXF_PAGE_SIZE:
            break;
        default:
            return EINVAL;
        }
        break;
    case ALE_DMA_PLAN_DEFERRED_PAGE_VALID8:
        if (width != 1 || value != RXF_VALID ||
            (offset != ALE_RXF0_PAGE0 && offset != ALE_RXF0_PAGE1))
            return EINVAL;
        break;
    case ALE_DMA_PLAN_DEFERRED_LOAD32:
        if (width != 4 || offset != ALE_DMA_BLOCK || value != DMA_BLOCK_LOAD)
            return EINVAL;
        break;
    default:
        return EINVAL;
    }
    item = &out->step[out->count++];
    item->offset = offset;
    item->value = value;
    item->width = width;
    item->kind = kind;
    return 0;
}

static int
make_wire_plan(const struct ale_dma_layout *layout, const struct ale_dma_precondition *p,
    const struct ale_tx_flow *tx, const struct ale_rx_flow *rx, struct ale_dma_register_plan *out)
{
    struct ale_dma_register_plan result = {0};
    struct ale_queue_plan geometry;
    unsigned int i;

    if (out == NULL || !precondition_valid(p) || !fresh_flows(tx, rx, &geometry) ||
        !layout_valid(layout, p, &geometry, &result.common_high))
        return EINVAL;
    result.layout = *layout;
    result.generation = p->generation;
    result.tx_ticket = tx->next_ticket;
    result.rx_ticket[0] = rx->pages[0].ticket;
    result.rx_ticket[1] = rx->pages[1].ticket;
    result.bar_base = p->bar_base;
    result.bar_bytes = p->bar_bytes;
    result.tx_entries = geometry.tx_entries;
    result.tx_capacity = geometry.tx_entries - ALE_TX_WIRE_GUARD;
    result.rx_page_bytes = geometry.rx_page_bytes;
    result.rx_backing_bytes = geometry.rx_backing_bytes;
    /* Exact NetBSD ale_init order, documented as an inert plan only. The
     * page-valid/load records are deferred, never executable by this core. */
    if (step(&result, ALE_TPD_ADDR_HI, result.common_high, 4, ALE_DMA_PLAN_LAYOUT32) != 0 ||
        step(&result, ALE_TPD_ADDR_LO, (uint32_t)layout->region[ALE_DMA_TX_RING].address, 4, ALE_DMA_PLAN_LAYOUT32) != 0 ||
        step(&result, ALE_TPD_CNT, geometry.tx_entries & TPD_CNT_MASK, 4, ALE_DMA_PLAN_LAYOUT32) != 0 ||
        step(&result, ALE_RXF0_PAGE0_ADDR_LO, (uint32_t)layout->region[ALE_DMA_RX_PAGE0].address, 4, ALE_DMA_PLAN_LAYOUT32) != 0 ||
        step(&result, ALE_RXF0_PAGE1_ADDR_LO, (uint32_t)layout->region[ALE_DMA_RX_PAGE1].address, 4, ALE_DMA_PLAN_LAYOUT32) != 0 ||
        step(&result, ALE_TX_CMB_ADDR_LO, (uint32_t)layout->region[ALE_DMA_TX_CMB].address, 4, ALE_DMA_PLAN_LAYOUT32) != 0 ||
        step(&result, ALE_RXF0_CMB0_ADDR_LO, (uint32_t)layout->region[ALE_DMA_RX_CMB0].address, 4, ALE_DMA_PLAN_LAYOUT32) != 0 ||
        step(&result, ALE_RXF0_CMB1_ADDR_LO, (uint32_t)layout->region[ALE_DMA_RX_CMB1].address, 4, ALE_DMA_PLAN_LAYOUT32) != 0 ||
        step(&result, ALE_RXF0_PAGE0, RXF_VALID, 1, ALE_DMA_PLAN_DEFERRED_PAGE_VALID8) != 0 ||
        step(&result, ALE_RXF0_PAGE1, RXF_VALID, 1, ALE_DMA_PLAN_DEFERRED_PAGE_VALID8) != 0 ||
        step(&result, ALE_RXF_PAGE_SIZE, geometry.rx_page_bytes, 4, ALE_DMA_PLAN_LAYOUT32) != 0 ||
        step(&result, ALE_DMA_BLOCK, DMA_BLOCK_LOAD, 4, ALE_DMA_PLAN_DEFERRED_LOAD32) != 0)
        return EINVAL;
    if (result.count != ALE_DMA_PLAN_STEPS)
        return EINVAL;
    for (i = 0; i < result.count; ++i) {
        const struct ale_dma_plan_step *item = &result.step[i];
        if (item->offset >= p->bar_bytes || item->width > p->bar_bytes - item->offset)
            return EINVAL;
    }
    *out = result;
    return 0;
}

int
ale_dma_plan_make(const struct ale_dma_layout *layout, const struct ale_dma_precondition *p,
    const struct ale_tx_flow *tx, const struct ale_rx_flow *rx, struct ale_dma_register_plan *out)
{
    /* phys_bytes is unsigned long in current MINIX i386. Do not expose
     * the synthetic 64-bit wire model as an accepted native layout. */
    if (layout == NULL || layout->address_bits != 32)
        return EINVAL;
    return make_wire_plan(layout, p, tx, rx, out);
}

int
ale_dma_plan_make_wire_model(const struct ale_dma_layout *layout, const struct ale_dma_precondition *p,
    const struct ale_tx_flow *tx, const struct ale_rx_flow *rx, struct ale_dma_register_plan *out)
{
    return make_wire_plan(layout, p, tx, rx, out);
}

static int
same_region(const struct ale_dma_region *a, const struct ale_dma_region *b)
{
    return a->address == b->address && a->lease_id == b->lease_id &&
        a->generation == b->generation && a->bytes == b->bytes &&
        a->segments == b->segments && a->evidence == b->evidence;
}

int
ale_dma_plan_matches(const struct ale_dma_layout *layout, const struct ale_dma_precondition *p,
    const struct ale_tx_flow *tx, const struct ale_rx_flow *rx, const struct ale_dma_register_plan *plan)
{
    struct ale_dma_register_plan expected;
    unsigned int i;
    int error;
    if (plan == NULL)
        return EINVAL;
    error = ale_dma_plan_make(layout, p, tx, rx, &expected);
    if (error != 0)
        return error;
    if (plan->generation != expected.generation || plan->tx_ticket != expected.tx_ticket ||
        plan->rx_ticket[0] != expected.rx_ticket[0] || plan->rx_ticket[1] != expected.rx_ticket[1] ||
        plan->bar_base != expected.bar_base || plan->bar_bytes != expected.bar_bytes ||
        plan->common_high != expected.common_high || plan->layout.address_bits != expected.layout.address_bits ||
        plan->tx_entries != expected.tx_entries || plan->tx_capacity != expected.tx_capacity ||
        plan->rx_page_bytes != expected.rx_page_bytes || plan->rx_backing_bytes != expected.rx_backing_bytes ||
        plan->count != expected.count)
        return EINVAL;
    for (i = 0; i < ALE_DMA_REGIONS; ++i)
        if (!same_region(&plan->layout.region[i], &expected.layout.region[i]))
            return EINVAL;
    for (i = 0; i < ALE_DMA_PLAN_STEPS; ++i) {
        if (plan->step[i].offset != expected.step[i].offset || plan->step[i].value != expected.step[i].value ||
            plan->step[i].width != expected.step[i].width || plan->step[i].kind != expected.step[i].kind)
            return EINVAL;
    }
    return 0;
}
