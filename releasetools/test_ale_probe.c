/* Host fixture for the actual L1E register control-plane implementation.
 * No hardware is accessed. */
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "ale_probe.h"
#include "ale_queue.h"

struct fake {
    uint32_t registers[ALE_MMIO_MIN / 4];
    unsigned int writes, delay_calls, master_polls, mdio_calls;
    unsigned int bmsr_reads, ssr_reads, bmcr_reads;
    unsigned int aner_reads, local_reads, partner_reads;
    unsigned int gtcr_reads, gtsr_reads, extsr_reads;
    unsigned int phyid2_reads;
    uint16_t bmsr, bmcr, ssr, phyid1, phyid2;
    uint16_t aner, local, partner;
    uint16_t gtcr, gtsr, extsr;
    int link_latch_low, link_changes, link_flaps;
    int media_changes, control_changes, autoneg_restarts, caps_change;
    int bad_reset, bad_mdio, bad_vpd;
    int media_reads_only, identity_changes;
    uint32_t dropped_write, inaccessible_read, reenable_reg, reenable_mask;
    unsigned int idle_reads;
};

static uint32_t read32(void *cookie, uint32_t off)
{
    struct fake *f = cookie;
    uint32_t *p = &f->registers[off/4];
    unsigned int reg;
    assert(off % 4 == 0 && off < ALE_MMIO_MIN);
    if (f->media_reads_only) assert(off == ALE_MDIO);
    if (off == f->inaccessible_read)
        return UINT32_MAX;
    if (off == ALE_IDLE_STATUS) {
        ++f->idle_reads;
        if (f->reenable_mask)
            f->registers[f->reenable_reg / 4] |= f->reenable_mask;
    }
    if (off == ALE_MASTER_CFG && *p != UINT32_MAX && (*p & MASTER_RESET)) {
        ++f->master_polls;
        if (!f->bad_reset)
            *p = 0x12340000;
    } else if (off == ALE_MDIO && (*p & MDIO_OP_EXECUTE)) {
        if (f->bad_mdio)
            return *p | MDIO_OP_BUSY;
        reg = (*p >> 16) & 31;
        if (*p & MDIO_OP_READ) {
            switch (reg) {
            case ALE_MDIO_PHYID1: *p = f->phyid1; break;
            case ALE_MDIO_PHYID2:
                *p = f->phyid2;
                if (++f->phyid2_reads == 2 && f->identity_changes)
                    *p ^= 0x0010U;
                break;
            case ALE_MDIO_BMCR:
                ++f->bmcr_reads;
                *p = f->bmcr;
                if (f->control_changes && f->bmcr_reads == 2)
                    *p &= ~ALE_BMCR_AUTOEN;
                break;
            case ALE_MDIO_ANER: ++f->aner_reads; *p = f->aner; break;
            case ALE_MDIO_ANAR: ++f->local_reads; *p = f->local; break;
            case ALE_MDIO_ANLPAR:
                ++f->partner_reads;
                *p = f->partner;
                break;
            case ALE_MDIO_GTCR: ++f->gtcr_reads; *p = f->gtcr; break;
            case ALE_MDIO_GTSR: ++f->gtsr_reads; *p = f->gtsr; break;
            case ALE_MDIO_EXTSR: ++f->extsr_reads; *p = f->extsr; break;
            case ALE_MDIO_ATPHY_SSR:
                ++f->ssr_reads;
                *p = f->ssr;
                if (f->media_changes && f->ssr_reads == 2)
                    *p = (*p & ~ALE_ATPHY_SSR_SPEED_MASK) | ALE_ATPHY_SSR_100;
                break;
            case ALE_MDIO_BMSR:
                ++f->bmsr_reads;
                *p = f->bmsr;
                if ((f->link_latch_low && f->bmsr_reads == 1) ||
                    (f->link_changes && f->bmsr_reads >= 3) ||
                    (f->link_flaps && f->bmsr_reads == 3))
                    *p &= ~ALE_BMSR_LINK;
                if (f->autoneg_restarts && f->bmsr_reads == 3)
                    *p &= ~ALE_BMSR_ACOMP;
                if (f->caps_change && f->bmsr_reads >= 3)
                    *p &= ~ALE_BMSR_100TXFDX;
                break;
            default: assert(0);
            }
        } else {
            /* The existing PHY analog initialization writes only debug
             * registers. New negotiation diagnostics must remain reads.
             */
            assert(reg == 0x1dU || reg == 0x1eU);
            *p = 0;
        }
    } else if (off == ALE_TWSI_CTRL && !f->bad_vpd) {
        *p &= ~TWSI_CTRL_SW_LD_START;
    }
    return *p;
}

static void write32(void *cookie, uint32_t off, uint32_t value)
{
    struct fake *f = cookie;
    assert(off % 4 == 0 && off < ALE_MMIO_MIN);
    if (f->media_reads_only)
        assert(off == ALE_MDIO && (value & MDIO_OP_READ));
    ++f->writes;
    if (off == ALE_INTR_MASK) assert(value == 0);
    if (off == ALE_MAC_CFG)
        assert((value & (MAC_CFG_TX_ENB | MAC_CFG_RX_ENB)) == 0);
    if (off == ALE_RXQ_CFG) assert(!(value & RXQ_CFG_ENB));
    if (off == ALE_TXQ_CFG) assert(!(value & TXQ_CFG_ENB));
    if (off == ALE_DMA_CFG)
        assert(!(value & (DMA_CFG_TXCMB_ENB | DMA_CFG_RXCMB_ENB)));
    if (off == ALE_MDIO) ++f->mdio_calls;
    if (off != f->dropped_write)
        f->registers[off / 4] = value;
}

static void write16(void *cookie, uint32_t off, uint16_t value)
{
    struct fake *f = cookie;
    assert(!f->media_reads_only);
    assert(off == ALE_GPHY_CTRL);
    ++f->writes;
    f->registers[off / 4] = value;
}

static void delay(void *cookie, unsigned int us)
{
    struct fake *f = cookie;
    assert(us > 0 && us <= 1000);
    assert(++f->delay_calls < 20000);
}

static struct ale_io init(struct fake *f)
{
    struct ale_io io = { f, read32, write32, write16, delay };
    memset(f, 0, sizeof(*f));
    f->dropped_write = f->inaccessible_read = UINT32_MAX;
    f->phyid1 = 0x004d;
    f->phyid2 = 0xd072;
    f->bmcr = ALE_BMCR_AUTOEN;
    f->aner = ALE_ANER_LPAN;
    f->gtcr = ALE_GTCR_ADV_FDX;
    f->gtsr = ALE_GTSR_ROLE_MASTER | ALE_GTSR_LOCAL_RX_OK |
        ALE_GTSR_REMOTE_RX_OK | ALE_GTSR_PEER_FDX;
    f->local = ALE_AN_CSMA | ALE_AN_PAUSE_SYM;
    f->partner = ALE_AN_CSMA | ALE_AN_PAUSE_SYM | ALE_ANLPAR_ACK;
    f->bmsr = 0x780d | ALE_BMSR_ACOMP | ALE_BMSR_EXTSTAT;
    f->extsr = ALE_EXTSR_1000TFDX;
    f->ssr = ALE_ATPHY_SSR_RESOLVED | ALE_ATPHY_SSR_DUPLEX |
        ALE_ATPHY_SSR_1000;
    f->link_latch_low = 1;
    f->registers[ALE_MASTER_CFG / 4] = 0x12340000;
    f->registers[ALE_SRAM_RX_FIFO_LEN / 4] = 2048;
    f->registers[ALE_SRAM_TX_FIFO_LEN / 4] = 1024;
    f->registers[ALE_PHY_STATUS / 4] = PHY_STATUS_100M;
    f->registers[ALE_PAR0 / 4] = 0x22334455;
    f->registers[ALE_PAR1 / 4] = 0x00000211;
    f->registers[ALE_MAC_CFG / 4] = MAC_CFG_TX_ENB | MAC_CFG_RX_ENB;
    f->registers[ALE_RXQ_CFG / 4] = RXQ_CFG_ENB;
    f->registers[ALE_TXQ_CFG / 4] = TXQ_CFG_ENB;
    f->registers[ALE_DMA_CFG / 4] = DMA_CFG_RXCMB_ENB | DMA_CFG_TXCMB_ENB;
    return io;
}

/* CPU-only geometry and queue bookkeeping; no device rings or data. */
static void test_queue_plan(void)
{
    struct ale_queue_plan p, saved;
    struct ale_tx_cursor c;
    unsigned int i;

    assert(ale_queue_plan_make(ALE_PLAN_TX_DEFAULT, &p) == 0);
    assert(p.tx_entries == 256 && p.tx_usable_entries == 255);
    assert(p.tx_ring_bytes == 4096 && p.tx_align == 8 &&
        p.tx_max_segments == 32);
    assert(p.rx_pages == 2 && p.rx_page_bytes == 196608);
    assert(p.rx_backing_bytes == 198144 && p.rx_align == 32 &&
        p.rx_max_record_bytes == 1568);
    assert(p.cmb_bytes == 4 && p.cmb_align == 32);

    assert(ale_queue_plan_make(ALE_PLAN_TX_MIN, &p) == 0);
    assert(p.tx_ring_bytes == 512 && p.tx_usable_entries == 31 &&
        p.tx_max_segments == 31);
    assert(ale_queue_plan_make(ALE_PLAN_TX_MAX, &p) == 0);
    assert(p.tx_ring_bytes == 16320 && p.tx_usable_entries == 1019);
    saved = p;
    assert(ale_queue_plan_make(33, &p) == EINVAL);
    assert(memcmp(&p, &saved, sizeof(p)) == 0);

    assert(ale_tx_cursor_init(32, &c) == 0);
    assert(c.entries == 32 && !c.producer && !c.consumer && !c.pending);
    assert(ale_tx_cursor_reserve(&c, 28) == 0);
    assert(c.pending == 28 && c.producer == 28);
    assert(ale_tx_cursor_retire(&c, 20) == 0);
    assert(c.pending == 8 && c.consumer == 20);
    assert(ale_tx_cursor_reserve(&c, 23) == 0);
    assert(c.pending == 31 && c.producer == 19);
    assert(ale_tx_cursor_reserve(&c, 1) == ENOSPC);
    assert(c.pending == 31 && c.producer == 19);
    assert(ale_tx_cursor_retire(&c, 31) == 0);
    assert(c.pending == 0 && c.producer == 19 && c.consumer == 19);

    /* Repeated ordinary reservation/retirement cycles across ring wrap. */
    for (i = 0; i < 100; ++i) {
        assert(ale_tx_cursor_reserve(&c, 7) == 0);
        assert(c.pending == 7);
        assert(ale_tx_cursor_retire(&c, 7) == 0);
        assert(c.pending == 0 && c.consumer == c.producer);
    }
    assert(c.producer == (19 + 700) % 32);

    /* A supported non-power-of-two geometry also wraps by its count. */
    assert(ale_tx_cursor_init(1020, &c) == 0);
    assert(ale_tx_cursor_reserve(&c, 1019) == 0);
    assert(ale_tx_cursor_retire(&c, 1010) == 0);
    assert(ale_tx_cursor_reserve(&c, 12) == 0);
    assert(c.pending == 21 && c.producer == 11);
    assert(ale_tx_cursor_retire(&c, 21) == 0);
    assert(c.pending == 0 && c.producer == 11 && c.consumer == 11);
}

/* CPU-only packet FIFO preserves software packet boundaries. */
static void test_tx_packets(void)
{
    struct ale_tx_packets queue;
    uint32_t slots;
    unsigned int i;

    assert(ale_tx_packets_init(32, &queue) == 0);
    assert(queue.packets == 0 && queue.cursor.pending == 0);
    slots = 99;
    assert(ale_tx_packets_peek(&queue, &slots) == ENOENT && slots == 99);
    assert(ale_tx_packets_push(&queue, 32) == ENOSPC);
    assert(ale_tx_packets_push(&queue, 0) == EINVAL);
    assert(ale_tx_packets_push(&queue, 33) == EINVAL);
    assert(queue.packets == 0 && queue.cursor.pending == 0);
    assert(ale_tx_packets_push(&queue, 5) == 0);
    assert(ale_tx_packets_push(&queue, 1) == 0);
    assert(ale_tx_packets_push(&queue, 25) == 0);
    assert(queue.packets == 3 && queue.cursor.pending == 31);
    assert(ale_tx_packets_push(&queue, 1) == ENOSPC);
    assert(ale_tx_packets_peek(&queue, &slots) == 0 && slots == 5);
    assert(queue.packets == 3 && queue.cursor.pending == 31);
    assert(ale_tx_packets_pop(&queue, &slots) == 0 && slots == 5);
    assert(ale_tx_packets_push(&queue, 3) == 0);
    assert(queue.packets == 3 && queue.cursor.pending == 29);
    assert(queue.cursor.producer == 2 && queue.cursor.consumer == 5);
    assert(ale_tx_packets_pop(&queue, &slots) == 0 && slots == 1);
    assert(ale_tx_packets_pop(&queue, &slots) == 0 && slots == 25);
    assert(ale_tx_packets_pop(&queue, &slots) == 0 && slots == 3);
    assert(queue.packets == 0 && queue.cursor.pending == 0 &&
        queue.cursor.consumer == queue.cursor.producer);

    /* A one-slot packet workload can wrap the packet metadata independently
     * of the descriptor count accounting. The FIFO remains in order.
     */
    for (i = 0; i < 80; ++i) {
        assert(ale_tx_packets_push(&queue, 1) == 0);
        assert(ale_tx_packets_push(&queue, 2) == 0);
        assert(ale_tx_packets_pop(&queue, &slots) == 0 && slots == 1);
        assert(ale_tx_packets_pop(&queue, &slots) == 0 && slots == 2);
    }
    assert(queue.first == (4 + 160) % 32);
    assert(queue.cursor.consumer == (34 + 240) % 32);

    /* Larger non-power-of-two rings support the default segment bound. */
    assert(ale_tx_packets_init(1020, &queue) == 0);
    for (i = 0; i < 100; ++i) {
        assert(ale_tx_packets_push(&queue, 32) == 0);
        assert(ale_tx_packets_push(&queue, 7) == 0);
        assert(ale_tx_packets_pop(&queue, &slots) == 0 && slots == 32);
        assert(ale_tx_packets_pop(&queue, &slots) == 0 && slots == 7);
    }
    assert(queue.packets == 0 && queue.cursor.pending == 0);
    assert(queue.cursor.consumer == 3900 % 1020);
}

/* CPU budget covers only ordered whole packet records. */
static void test_tx_prefix(void)
{
    struct ale_tx_packets queue;
    struct ale_tx_retire_result retired;
    uint32_t slots;
    unsigned int i;

    assert(ale_tx_packets_init(32, &queue) == 0);
    assert(ale_tx_packets_retire_prefix(&queue, 0, &retired) == 0);
    assert(retired.slots == 0 && retired.packets == 0);
    assert(ale_tx_packets_push(&queue, 5) == 0);
    assert(ale_tx_packets_push(&queue, 1) == 0);
    assert(ale_tx_packets_push(&queue, 25) == 0);
    assert(ale_tx_packets_retire_prefix(&queue, 4, &retired) == 0);
    assert(retired.slots == 0 && retired.packets == 0 &&
        queue.cursor.pending == 31 && queue.packets == 3);
    assert(ale_tx_packets_retire_prefix(&queue, 9, &retired) == 0);
    assert(retired.slots == 6 && retired.packets == 2 &&
        queue.cursor.pending == 25 && queue.packets == 1);
    assert(ale_tx_packets_peek(&queue, &slots) == 0 && slots == 25);
    assert(ale_tx_packets_push(&queue, 5) == 0);
    assert(queue.cursor.producer == 4 && queue.cursor.consumer == 6);
    assert(ale_tx_packets_retire_prefix(&queue, 31, &retired) == EINVAL);
    assert(retired.slots == 6 && retired.packets == 2 &&
        queue.cursor.pending == 30 && queue.packets == 2);
    assert(ale_tx_packets_retire_prefix(&queue, 30, &retired) == 0);
    assert(retired.slots == 30 && retired.packets == 2 &&
        queue.cursor.pending == 0 && queue.packets == 0 &&
        queue.cursor.producer == 4 && queue.cursor.consumer == 4);

    /* Repeated finite batches wrap ordinary software metadata indices. */
    assert(ale_tx_packets_init(1020, &queue) == 0);
    for (i = 0; i < 360; ++i) {
        assert(ale_tx_packets_push(&queue, 3) == 0);
        assert(ale_tx_packets_push(&queue, 7) == 0);
        assert(ale_tx_packets_push(&queue, 32) == 0);
        assert(ale_tx_packets_retire_prefix(&queue, 10, &retired) == 0);
        assert(retired.slots == 10 && retired.packets == 2);
        assert(ale_tx_packets_retire_prefix(&queue, 32, &retired) == 0);
        assert(retired.slots == 32 && retired.packets == 1);
        assert(queue.cursor.pending == 0 && queue.packets == 0);
    }
    assert(queue.cursor.consumer == (360 * 42) % 1020);
    assert(queue.first == (360 * 3) % 1020);
}

/* CPU-only RX geometry and single-page accounting, never device data. */
static void test_rx_geometry(void)
{
    struct ale_rx_record_plan r, saved;
    struct ale_rx_page_cursor cursor;
    unsigned int i;

    assert(ale_rx_record_plan_make(0, 64, &r) == 0);
    assert(r.record_offset == 0 && r.frame_offset == 16 &&
        r.frame_bytes == 64 && r.frame_no_fcs_bytes == 60 &&
        r.occupied_bytes == 96 && r.next_offset == 96 && !r.page_end);
    assert(ale_rx_record_plan_make(96, 1518, &r) == 0);
    assert(r.frame_bytes == 1518 && r.frame_no_fcs_bytes == 1514 &&
        r.occupied_bytes == 1536 && r.next_offset == 1632 && !r.page_end);
    assert(ale_rx_record_plan_make(1632, 1522, &r) == 0);
    assert(r.frame_bytes == 1522 && r.frame_no_fcs_bytes == 1518 &&
        r.occupied_bytes == 1568 && r.next_offset == 3200 && !r.page_end);
    saved = r;
    assert(ale_rx_record_plan_make(0, 9000, &r) == EINVAL);
    assert(r.next_offset == saved.next_offset &&
        r.frame_bytes == saved.frame_bytes);

    /* Standard frames can reach the nominal page end exactly. */
    assert(ale_rx_page_cursor_init(0, &cursor) == 0);
    for (i = 0; i < 128; ++i) {
        assert(ale_rx_page_cursor_advance(&cursor, 1518, &r) == 0);
        assert(cursor.page == 0 && cursor.next_offset == (i + 1U) * 1536);
    }
    assert(cursor.finished && cursor.next_offset == 196608 && r.page_end);
    saved = r;
    assert(ale_rx_page_cursor_advance(&cursor, 1518, &r) == ENOSPC);
    assert(r.next_offset == saved.next_offset && cursor.page == 0);

    /* A final tagged frame can also extend into the separately sized
     * backing tail; the logical cursor stops rather than recycling.
     */
    assert(ale_rx_page_cursor_init(1, &cursor) == 0);
    for (i = 0; i < 125; ++i)
        assert(ale_rx_page_cursor_advance(&cursor, 1522, &r) == 0);
    assert(!cursor.finished && cursor.next_offset == 196000);
    assert(ale_rx_page_cursor_advance(&cursor, 1522, &r) == 0);
    assert(cursor.finished && cursor.next_offset == 197568 &&
        r.page_end && cursor.page == 1);
    assert(ale_rx_record_plan_make(196608 - 32, 1522, &r) == 0);
    assert(r.next_offset == 198144 && r.page_end);

    assert(ale_rx_page_cursor_init(0, &cursor) == 0);
    assert(!cursor.finished && cursor.next_offset == 0 && cursor.page == 0);
    saved = r;
    assert(ale_rx_page_cursor_advance(&cursor, 9000, &r) == EINVAL);
    assert(cursor.next_offset == 0 && !cursor.finished &&
        r.next_offset == saved.next_offset);
}

/* Ordinary full-duplex copper base-page pause resolution matrix. */
static void test_pause_status(void)
{
    struct fake f;
    struct ale_io io;
    struct ale_info info;
    unsigned int local, partner;
    static const uint16_t advertise[] = {
        0, ALE_AN_PAUSE_SYM, ALE_AN_PAUSE_ASYM,
        ALE_AN_PAUSE_SYM | ALE_AN_PAUSE_ASYM
    };
    static const enum ale_pause_state expected[4][4] = {
        {ALE_PAUSE_NONE, ALE_PAUSE_NONE, ALE_PAUSE_NONE, ALE_PAUSE_NONE},
        {ALE_PAUSE_NONE, ALE_PAUSE_BOTH, ALE_PAUSE_NONE, ALE_PAUSE_BOTH},
        {ALE_PAUSE_NONE, ALE_PAUSE_NONE, ALE_PAUSE_NONE, ALE_PAUSE_TX},
        {ALE_PAUSE_NONE, ALE_PAUSE_BOTH, ALE_PAUSE_RX, ALE_PAUSE_BOTH}
    };

    for (local = 0; local < 4; ++local) {
        for (partner = 0; partner < 4; ++partner) {
            io = init(&f);
            f.local = ALE_AN_CSMA | advertise[local];
            f.partner = ALE_AN_CSMA | ALE_ANLPAR_ACK | advertise[partner];
            assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
            assert(info.media == ALE_MEDIA_RESOLVED &&
                info.pause == expected[local][partner]);
            assert(f.local_reads == 1 && f.partner_reads == 1);
        }
    }

    io = init(&f);
    f.ssr &= ~ALE_ATPHY_SSR_DUPLEX;
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.pause == ALE_PAUSE_NOT_APPLICABLE && f.aner_reads == 0);

    io = init(&f);
    f.bmcr = ALE_BMCR_FDX; /* manually selected 10 Mbps full-duplex link */
    f.ssr = ALE_ATPHY_SSR_RESOLVED | ALE_ATPHY_SSR_DUPLEX | ALE_ATPHY_SSR_10;
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.pause == ALE_PAUSE_NOT_APPLICABLE && f.aner_reads == 0);

    io = init(&f);
    f.aner = 0; /* partner does not support autonegotiation */
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.pause == ALE_PAUSE_UNKNOWN && f.local_reads == 0);

    io = init(&f);
    f.partner &= ~ALE_ANLPAR_ACK; /* no qualified base-page exchange */
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.pause == ALE_PAUSE_UNKNOWN);

    io = init(&f);
    f.media_changes = 1; /* re-negotiated while sample was collected */
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.media == ALE_MEDIA_UNRESOLVED &&
        info.pause == ALE_PAUSE_UNKNOWN);

    io = init(&f);
    f.control_changes = 1;
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.media == ALE_MEDIA_UNRESOLVED &&
        info.pause == ALE_PAUSE_UNKNOWN);

    io = init(&f);
    f.link_flaps = 1;
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.media == ALE_MEDIA_UNRESOLVED &&
        info.pause == ALE_PAUSE_UNKNOWN);

    /* A negotiation restart can be observed while the physical link is
     * still reported up. A later completed sample does not qualify the
     * pause direction gathered before that restart.
     */
    io = init(&f);
    f.autoneg_restarts = 1;
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.media == ALE_MEDIA_UNRESOLVED &&
        info.pause == ALE_PAUSE_UNKNOWN);
    assert(info.phy_status & ALE_BMSR_LINK);

    io = init(&f);
    f.bmcr |= ALE_BMCR_STARTNEG;
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.media == ALE_MEDIA_UNRESOLVED &&
        info.pause == ALE_PAUSE_UNKNOWN && f.ssr_reads == 0 &&
        f.aner_reads == 0);
}

/* CPU-only lifecycle across the two logical RX page labels. */
static void test_rx_page_pair(void)
{
    struct ale_rx_page_pair pair;
    struct ale_rx_pair_step step;
    unsigned int i;

    assert(ale_rx_pair_init(&pair) == 0);
    assert(pair.active == 0 && !pair.pages[0].finished &&
        !pair.pages[1].finished);
    assert(ale_rx_pair_select_next(&pair) == EBUSY);
    assert(ale_rx_pair_reinit_inactive(&pair, 0) == EBUSY);
    assert(ale_rx_pair_reinit_inactive(&pair, 1) == EBUSY);

    /* A standard-frame workload fills the first logical page exactly. */
    for (i = 0; i < 128; ++i) {
        assert(ale_rx_pair_advance(&pair, 1518, &step) == 0);
        assert(step.page == 0 && pair.active == 0);
        assert(pair.pages[1].next_offset == 0);
    }
    assert(step.record.page_end && pair.pages[0].finished);
    assert(ale_rx_pair_advance(&pair, 1518, &step) == ENOSPC);
    assert(pair.active == 0); /* no automatic page switch */
    assert(ale_rx_pair_reinit_inactive(&pair, 0) == EBUSY);
    assert(ale_rx_pair_select_next(&pair) == 0);
    assert(pair.active == 1 && pair.pages[0].finished);

    /* The second page ends with an ordinary tagged-frame backing tail.
     * Neither page becomes available automatically or changes its label.
     */
    for (i = 0; i < 126; ++i) {
        assert(ale_rx_pair_advance(&pair, 1522, &step) == 0);
        assert(step.page == 1 && pair.active == 1);
    }
    assert(step.record.page_end && pair.pages[1].finished);
    assert(ale_rx_pair_select_next(&pair) == ENOSPC);
    assert(ale_rx_pair_advance(&pair, 1522, &step) == ENOSPC);
    assert(pair.active == 1 && pair.pages[0].finished);

    /* Explicit software reinitialization of the inactive, already
     * accounted label and explicit selection, never hardware reuse.
     */
    assert(ale_rx_pair_reinit_inactive(&pair, 0) == 0);
    assert(!pair.pages[0].finished && pair.pages[0].next_offset == 0 &&
        pair.active == 1 && pair.pages[1].finished);
    assert(ale_rx_pair_select_next(&pair) == 0);
    assert(pair.active == 0);
    assert(ale_rx_pair_advance(&pair, 64, &step) == 0);
    assert(step.page == 0 && step.record.next_offset == 96);
    assert(ale_rx_pair_select_next(&pair) == EBUSY);
    assert(ale_rx_pair_reinit_inactive(&pair, 1) == 0);
    assert(!pair.pages[1].finished && pair.pages[1].next_offset == 0);
}

/* Read-only Gigabit negotiated PHY timing-role diagnostics. */
static void test_1000t_role(void)
{
    struct fake f;
    struct ale_io io;
    struct ale_info info;

    io = init(&f);
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.role_1000t == ALE_1000T_MASTER && f.gtcr_reads == 1 &&
        f.gtsr_reads == 1);

    io = init(&f);
    f.gtsr &= ~ALE_GTSR_ROLE_MASTER;
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.role_1000t == ALE_1000T_SLAVE);

    io = init(&f);
    f.gtcr = ALE_GTCR_ADV_HDX;
    f.gtsr = (f.gtsr & ~ALE_GTSR_PEER_FDX) | ALE_GTSR_PEER_HDX;
    f.ssr &= ~ALE_ATPHY_SSR_DUPLEX;
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.role_1000t == ALE_1000T_MASTER &&
        info.pause == ALE_PAUSE_NOT_APPLICABLE);

    io = init(&f);
    f.ssr = ALE_ATPHY_SSR_RESOLVED | ALE_ATPHY_SSR_DUPLEX |
        ALE_ATPHY_SSR_100;
    assert(ale_probe_hw(&io, 0xf0, 0, &info) == 0);
    assert(info.role_1000t == ALE_1000T_NOT_APPLICABLE &&
        f.gtcr_reads == 0 && f.gtsr_reads == 0);

    io = init(&f);
    f.gtsr &= ~ALE_GTSR_REMOTE_RX_OK; /* receiver not yet ready */
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.role_1000t == ALE_1000T_UNKNOWN);

    io = init(&f);
    f.gtcr = 0; /* no qualified local Gigabit advertisement */
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.role_1000t == ALE_1000T_UNKNOWN &&
        f.gtcr_reads == 1 && f.gtsr_reads == 0);

    io = init(&f);
    f.gtsr &= ~ALE_GTSR_PEER_FDX; /* no qualified matching peer ability */
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.role_1000t == ALE_1000T_UNKNOWN);

    io = init(&f);
    f.gtsr |= ALE_GTSR_ROLE_FAULT;
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.role_1000t == ALE_1000T_UNKNOWN);

    io = init(&f);
    f.media_changes = 1; /* re-negotiated while sample was collected */
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.media == ALE_MEDIA_UNRESOLVED &&
        info.role_1000t == ALE_1000T_UNKNOWN);

    io = init(&f);
    f.autoneg_restarts = 1;
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.media == ALE_MEDIA_UNRESOLVED &&
        info.role_1000t == ALE_1000T_UNKNOWN);
}

/* Static copper capabilities are distinct from the current PHY media. */
static void test_phy_caps(void)
{
    struct fake f;
    struct ale_io io;
    struct ale_info info;

    io = init(&f);
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.phy_caps_valid && info.phy_ext_sampled && f.extsr_reads == 1);
    assert((info.phy_base_caps & ALE_BMSR_10THDX) &&
        (info.phy_base_caps & ALE_BMSR_10TFDX) &&
        (info.phy_base_caps & ALE_BMSR_100TXHDX) &&
        (info.phy_base_caps & ALE_BMSR_100TXFDX) &&
        (info.phy_base_caps & ALE_BMSR_ANEG));
    assert(info.phy_ext_caps == ALE_EXTSR_1000TFDX);

    io = init(&f);
    f.bmsr &= ~ALE_BMSR_EXTSTAT; /* conventional non-extended PHY sample */
    f.ssr = ALE_ATPHY_SSR_RESOLVED | ALE_ATPHY_SSR_DUPLEX |
        ALE_ATPHY_SSR_100;
    assert(ale_probe_hw(&io, 0xf0, 0, &info) == 0);
    assert(info.phy_caps_valid && !info.phy_ext_sampled && f.extsr_reads == 0);

    io = init(&f);
    f.bmsr &= ~ALE_BMSR_LINK; /* capability information independent of link */
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.media == ALE_MEDIA_DOWN && info.phy_caps_valid &&
        info.phy_ext_sampled);

    io = init(&f);
    f.bmcr |= ALE_BMCR_PDOWN;
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.media == ALE_MEDIA_INACTIVE && info.phy_caps_valid &&
        !info.phy_ext_sampled && f.extsr_reads == 0);

    io = init(&f);
    f.phyid2 = 0xd092; /* model not on the known atphy list */
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.media == ALE_MEDIA_UNKNOWN_PHY && info.phy_caps_valid &&
        !info.phy_ext_sampled && f.extsr_reads == 0);

    io = init(&f);
    f.caps_change = 1; /* inconsistent static capability sample */
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(!info.phy_caps_valid && !info.phy_ext_sampled);
}

/* Confirm that a dropped disable write or a reappearing enable cannot
 * be hidden by a zero idle register. Exercise actual probe entry too. */
static void test_quiesce_readback(void)
{
    static const struct { uint32_t reg, mask; } fields[] = {
        { ALE_INTR_MASK, 1 }, { ALE_TXQ_CFG, TXQ_CFG_ENB },
        { ALE_RXQ_CFG, RXQ_CFG_ENB }, { ALE_DMA_CFG, DMA_CFG_TXCMB_ENB },
        { ALE_DMA_CFG, DMA_CFG_RXCMB_ENB }, { ALE_MAC_CFG, MAC_CFG_TX_ENB },
        { ALE_MAC_CFG, MAC_CFG_RX_ENB }
    };
    struct fake f;
    struct ale_io io;
    struct ale_info info, untouched;
    unsigned int i;

    memset(&untouched, 0xab, sizeof(untouched));
    for (i = 0; i < sizeof(fields) / sizeof(fields[0]); ++i) {
        io = init(&f);
        f.registers[fields[i].reg / 4] |= fields[i].mask;
        f.dropped_write = fields[i].reg;
        info = untouched;
        assert(ale_probe_hw(&io, 0xb0, 0, &info) == EIO);
        assert(!f.mdio_calls && !f.master_polls);
        assert(!memcmp(&info, &untouched, sizeof(info)));
        assert(f.registers[ALE_IDLE_STATUS / 4] == 0);
        assert(f.registers[fields[i].reg / 4] & fields[i].mask);

        io = init(&f);
        f.inaccessible_read = fields[i].reg;
        assert(ale_quiesce(&io) == EIO);
        assert(!f.mdio_calls);

        io = init(&f);
        f.reenable_reg = fields[i].reg;
        f.reenable_mask = fields[i].mask;
        assert(ale_quiesce(&io) == EIO);
        assert(f.idle_reads == 1);
    }
    io = init(&f);
    f.registers[ALE_MAC_CFG / 4] |= 0x100;
    assert(ale_quiesce(&io) == 0);
    assert(f.registers[ALE_MAC_CFG / 4] == 0x100);
    assert(ale_quiesce(NULL) == EINVAL);
    io.read32 = NULL;
    assert(ale_quiesce(&io) == EINVAL);
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == EINVAL);
    io = init(&f);
    assert(ale_probe_hw(&io, 0xb0, 0, NULL) == EINVAL && !f.writes);
}

static void
assert_unavailable(const struct ale_info *info)
{
    assert(info->media == ALE_MEDIA_UNAVAILABLE && !info->speed_mbps &&
        !info->full_duplex && info->pause == ALE_PAUSE_UNKNOWN &&
        info->role_1000t == ALE_1000T_UNKNOWN && !info->phy_status &&
        !info->phy_control && !info->phy_caps_valid &&
        !info->phy_ext_sampled && !info->phy_base_caps && !info->phy_ext_caps);
}

static void
test_media_refresh(void)
{
    struct fake f;
    struct ale_io io = init(&f);
    struct ale_info info, original;
    enum ale_link_event event = ALE_LINK_CHANGED;

    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.media == ALE_MEDIA_RESOLVED && info.speed_mbps == 1000);
    original = info;
    f.media_reads_only = 1;

    assert(ale_media_refresh(&io, &info, &event) == 0);
    assert(event == ALE_LINK_UNCHANGED && info.speed_mbps == 1000);
    f.ssr = ALE_ATPHY_SSR_RESOLVED | ALE_ATPHY_SSR_DUPLEX | ALE_ATPHY_SSR_100;
    assert(ale_media_refresh(&io, &info, &event) == 0);
    assert(event == ALE_LINK_CHANGED && info.speed_mbps == 100 &&
        info.role_1000t == ALE_1000T_NOT_APPLICABLE);
    assert(ale_media_refresh(&io, &info, &event) == 0 &&
        event == ALE_LINK_UNCHANGED);

    /* A physical link loss clears all negotiated fields. A repeated
     * down sample is not a second transition. */
    f.bmsr &= ~ALE_BMSR_LINK;
    assert(ale_media_refresh(&io, &info, &event) == 0);
    assert(event == ALE_LINK_DOWN && info.media == ALE_MEDIA_DOWN &&
        !info.speed_mbps && !info.full_duplex &&
        info.pause == ALE_PAUSE_UNKNOWN && info.role_1000t == ALE_1000T_UNKNOWN);
    assert(ale_media_refresh(&io, &info, &event) == 0 &&
        event == ALE_LINK_UNCHANGED);
    f.bmsr |= ALE_BMSR_LINK;
    f.bmsr &= ~ALE_BMSR_ACOMP;
    assert(ale_media_refresh(&io, &info, &event) == 0);
    assert(event == ALE_LINK_CHANGED && info.media == ALE_MEDIA_UNRESOLVED &&
        !info.speed_mbps);
    assert(ale_media_refresh(&io, &info, &event) == 0 &&
        event == ALE_LINK_UNCHANGED);
    f.bmsr |= ALE_BMSR_ACOMP;
    assert(ale_media_refresh(&io, &info, &event) == 0 && event == ALE_LINK_UP);
    f.partner &= ~ALE_AN_PAUSE_SYM;
    assert(ale_media_refresh(&io, &info, &event) == 0 &&
        event == ALE_LINK_CHANGED && info.pause == ALE_PAUSE_NONE);
    f.ssr &= ~ALE_ATPHY_SSR_DUPLEX;
    assert(ale_media_refresh(&io, &info, &event) == 0 &&
        event == ALE_LINK_CHANGED && !info.full_duplex &&
        info.pause == ALE_PAUSE_NOT_APPLICABLE);

    f.bmcr |= ALE_BMCR_PDOWN;
    assert(ale_media_refresh(&io, &info, &event) == 0 &&
        event == ALE_LINK_DOWN && info.media == ALE_MEDIA_INACTIVE &&
        !info.speed_mbps && !info.full_duplex);
    assert(ale_media_refresh(&io, &info, &event) == 0 &&
        event == ALE_LINK_UNCHANGED);
    f.bmcr &= ~ALE_BMCR_PDOWN;
    assert(ale_media_refresh(&io, &info, &event) == 0 && event == ALE_LINK_UP);

    /* A bounded MDIO timeout reports an unavailable observation instead
     * of carrying the previous negotiated media into another poll. */
    f.bad_mdio = 1;
    assert(ale_media_refresh(&io, &info, &event) == ETIMEDOUT &&
        event == ALE_LINK_DOWN);
    assert_unavailable(&info);
    assert(ale_media_refresh(&io, &info, &event) == ETIMEDOUT &&
        event == ALE_LINK_UNCHANGED);
    assert_unavailable(&info);
    f.bad_mdio = 0;
    assert(ale_media_refresh(&io, &info, &event) == 0 && event == ALE_LINK_UP);

    /* Match captured PHY identity both before and after the sample. */
    f.phyid2 ^= 0x0010U;
    assert(ale_media_refresh(&io, &info, &event) == EIO && event == ALE_LINK_DOWN);
    assert_unavailable(&info);
    f.phyid2 ^= 0x0010U;
    assert(ale_media_refresh(&io, &info, &event) == 0 && event == ALE_LINK_UP);
    f.phyid2_reads = 0;
    f.identity_changes = 1;
    assert(ale_media_refresh(&io, &info, &event) == EIO && event == ALE_LINK_DOWN);
    assert_unavailable(&info);
    f.identity_changes = 0;
    assert(ale_media_refresh(&io, &info, &event) == 0 && event == ALE_LINK_UP);

    /* Sampling never replaces the identity or controller's sizing data. */
    assert(info.phy_id1 == original.phy_id1 && info.phy_id2 == original.phy_id2 &&
        info.chip == original.chip && info.rx_fifo == original.rx_fifo &&
        info.tx_fifo == original.tx_fifo && !memcmp(info.mac, original.mac, 6));
    assert(ale_media_refresh(NULL, &info, &event) == EINVAL && event == ALE_LINK_UP);
    assert(info.media == ALE_MEDIA_RESOLVED);
    puts("ALE repeatable link lifecycle: resolved media, transitions, timeout and PHY identity passed");
}

int main(void)
{
    struct fake f;
    struct ale_io io;
    struct ale_info info, untouched;
    const uint8_t mac[] = {2, 0x11, 0x22, 0x33, 0x44, 0x55};

    assert(ale_match(0x1969, 0x1026, 2, 0));
    assert(!ale_match(0x1969, 0x2048, 2, 0));
    assert(!ale_match(0x1969, 0x1026, 3, 0));
    assert(!ale_match(0x8086, 0x1026, 2, 0));
    assert(ale_bar_valid(0xf0000000, 0, 0xf0000000, 0x4000, 0));
    assert(ale_bar_valid(0xf0000004, 0, 0xf0000000, 0x4000, 0));
    assert(!ale_bar_valid(0xf0000004, 1, 0xf0000000, 0x4000, 0));
    assert(!ale_bar_valid(0, 0, 0, 0x4000, 0));
    assert(!ale_bar_valid(0xf0000000, 0, 0xf0000000, 0x4000, 1));
    assert(!ale_bar_valid(0xf0000000, 0, 0xf0000000, 0x1604, 0));
    assert(!ale_bar_valid(0xfffff000, 0, 0xfffff000, 0x4000, 0));
    assert(!ale_bar_valid(0xf0000000, 0, 0xf0000000, 0x5000, 0));
    assert(!ale_bar_valid(0xf0000000, 0, 0xf0004000, 0x4000, 0));

    io = init(&f);
    assert(ale_probe_hw(&io, 0xb0, 1, &info) == 0);
    assert(memcmp(info.mac, mac, sizeof(mac)) == 0);
    assert(info.gigabit_variant && info.chip == 0x1234);
    assert(info.rx_fifo == 2048 && info.tx_fifo == 1024);
    assert(info.phy_id1 == 0x004d && info.phy_id2 == 0xd072);
    assert(info.phy_status & ALE_BMSR_LINK);
    assert(info.media == ALE_MEDIA_RESOLVED && info.speed_mbps == 1000 &&
        info.full_duplex);
    assert(f.bmsr_reads == 4 && f.mdio_calls == 26 && f.ssr_reads == 2 &&
        f.bmcr_reads == 2);
    assert(info.pause == ALE_PAUSE_BOTH && f.aner_reads == 1 &&
        f.local_reads == 1 && f.partner_reads == 1);
    assert(ale_quiesce(&io) == 0);

    io = init(&f);
    assert(ale_probe_hw(&io, 0xf0, 0, &info) == 0);
    assert(!info.gigabit_variant);
    assert(f.registers[ALE_TWSI_CTRL/4] == 0);

    io = init(&f);
    f.ssr = ALE_ATPHY_SSR_RESOLVED | ALE_ATPHY_SSR_DUPLEX |
        ALE_ATPHY_SSR_100;
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.media == ALE_MEDIA_RESOLVED && info.speed_mbps == 100 &&
        info.full_duplex);

    io = init(&f);
    f.bmcr = 0; /* manually selected mode */
    f.bmsr &= ~ALE_BMSR_ACOMP;
    f.ssr = ALE_ATPHY_SSR_RESOLVED | ALE_ATPHY_SSR_10;
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.media == ALE_MEDIA_RESOLVED && info.speed_mbps == 10 &&
        !info.full_duplex);

    io = init(&f);
    f.bmsr &= ~ALE_BMSR_LINK; /* disconnected physical cable */
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.media == ALE_MEDIA_DOWN && info.speed_mbps == 0 &&
        f.ssr_reads == 0 && f.bmsr_reads == 2);

    io = init(&f);
    f.bmsr &= ~ALE_BMSR_ACOMP; /* still negotiating */
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.media == ALE_MEDIA_UNRESOLVED && info.speed_mbps == 0 &&
        f.ssr_reads == 0);

    io = init(&f);
    f.ssr &= ~ALE_ATPHY_SSR_RESOLVED;
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.media == ALE_MEDIA_UNRESOLVED && info.speed_mbps == 0);

    io = init(&f);
    f.link_changes = 1; /* cable disconnected during sample */
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.media == ALE_MEDIA_DOWN && info.speed_mbps == 0 &&
        !(info.phy_status & ALE_BMSR_LINK));

    io = init(&f);
    f.link_flaps = 1; /* link recovered but a new sample is needed */
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.media == ALE_MEDIA_UNRESOLVED && info.speed_mbps == 0 &&
        (info.phy_status & ALE_BMSR_LINK));

    io = init(&f);
    f.bmcr |= ALE_BMCR_ISO;
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.media == ALE_MEDIA_INACTIVE && info.speed_mbps == 0 &&
        f.ssr_reads == 0);

    io = init(&f);
    f.phyid2 = 0xd092; /* model not on the atphy list */
    assert(ale_probe_hw(&io, 0xb0, 0, &info) == 0);
    assert(info.media == ALE_MEDIA_UNKNOWN_PHY && info.speed_mbps == 0 &&
        f.ssr_reads == 0);

    memset(&untouched, 0xab, sizeof(untouched));

    io = init(&f); info = untouched;
    f.registers[ALE_MASTER_CFG/4] = UINT32_MAX;
    assert(ale_probe_hw(&io, 0xb0, 1, &info) == EIO && f.writes == 0);
    assert(memcmp(&info, &untouched, sizeof(info)) == 0);

    io = init(&f); info = untouched; f.bad_reset = 1;
    assert(ale_probe_hw(&io, 0xb0, 1, &info) == ETIMEDOUT);
    assert(f.master_polls == ALE_RESET_POLLS && f.mdio_calls == 10);
    assert(memcmp(&info, &untouched, sizeof(info)) == 0);

    io = init(&f); info = untouched; f.bad_mdio = 1;
    assert(ale_probe_hw(&io, 0xb0, 1, &info) == ETIMEDOUT);
    assert(f.mdio_calls == 1 && f.master_polls == 0);
    assert(memcmp(&info, &untouched, sizeof(info)) == 0);

    io = init(&f); info = untouched; f.bad_vpd = 1;
    assert(ale_probe_hw(&io, 0xb0, 1, &info) == ETIMEDOUT);
    assert(f.mdio_calls == 10);
    assert(memcmp(&info, &untouched, sizeof(info)) == 0);

    io = init(&f); info = untouched;
    f.registers[ALE_PAR0/4] = f.registers[ALE_PAR1/4] = 0;
    assert(ale_probe_hw(&io, 0xb0, 1, &info) == EIO);
    assert(memcmp(&info, &untouched, sizeof(info)) == 0);

    io = init(&f); info = untouched;
    f.registers[ALE_PAR1/4] = 0x0100; /* multicast */
    assert(ale_probe_hw(&io, 0xb0, 1, &info) == EIO);
    assert(memcmp(&info, &untouched, sizeof(info)) == 0);

    io = init(&f); info = untouched;
    f.registers[ALE_IDLE_STATUS/4] = 1;
    assert(ale_probe_hw(&io, 0xb0, 1, &info) == ETIMEDOUT);
    assert(f.mdio_calls == 0 && f.master_polls == 0);
    test_quiesce_readback();
    test_queue_plan();
    test_tx_packets();
    test_tx_prefix();
    test_rx_geometry();
    test_rx_page_pair();
    test_pause_status();
    test_1000t_role();
    test_phy_caps();
    test_media_refresh();
    puts("Atheros L1E control-plane and CPU queue-plan host fixtures passed");
    return 0;
}
