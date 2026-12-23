/* Host fixture for the actual L1E register control-plane implementation.
 * No hardware is accessed. */
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "ale_probe.h"

struct fake {
    uint32_t registers[ALE_MMIO_MIN / 4];
    unsigned int writes, delay_calls, master_polls, mdio_calls;
    unsigned int bmsr_reads;
    int bad_reset, bad_mdio, bad_vpd;
};

static uint32_t read32(void *cookie, uint32_t off)
{
    struct fake *f = cookie;
    uint32_t *p = &f->registers[off/4];
    unsigned int reg;
    assert(off % 4 == 0 && off < ALE_MMIO_MIN);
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
            case ALE_MDIO_PHYID1: *p = 0x004d; break;
            case ALE_MDIO_PHYID2: *p = 0xd072; break;
            case ALE_MDIO_BMSR:
                *p = ++f->bmsr_reads == 1 ? 0x7809 : 0x780d;
                break;
            default: assert(0);
            }
        } else {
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
    ++f->writes;
    if (off == ALE_INTR_MASK) assert(value == 0);
    if (off == ALE_MAC_CFG)
        assert((value & (MAC_CFG_TX_ENB | MAC_CFG_RX_ENB)) == 0);
    if (off == ALE_RXQ_CFG) assert(!(value & RXQ_CFG_ENB));
    if (off == ALE_TXQ_CFG) assert(!(value & TXQ_CFG_ENB));
    if (off == ALE_DMA_CFG)
        assert(!(value & (DMA_CFG_TXCMB_ENB | DMA_CFG_RXCMB_ENB)));
    if (off == ALE_MDIO) ++f->mdio_calls;
    f->registers[off / 4] = value;
}

static void write16(void *cookie, uint32_t off, uint16_t value)
{
    struct fake *f = cookie;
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
    assert(f.bmsr_reads == 2 && f.mdio_calls == 14);
    assert(ale_quiesce(&io) == 0);

    io = init(&f);
    assert(ale_probe_hw(&io, 0xf0, 0, &info) == 0);
    assert(!info.gigabit_variant);
    assert(f.registers[ALE_TWSI_CTRL/4] == 0);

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
    puts("Atheros L1E control-plane host fixtures passed");
    return 0;
}
