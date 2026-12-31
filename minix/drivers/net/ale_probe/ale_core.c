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

/*-
 * Copyright (c) 1998, 1999, 2000, 2001 The NetBSD Foundation, Inc.
 * All rights reserved.
 *
 * This code is derived from software contributed to The NetBSD Foundation
 * by Jason R. Thorpe of the Numerical Aerospace Simulation Facility,
 * NASA Ames Research Center.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions
 * are met:
 * 1. Redistributions of source code must retain the above copyright
 *    notice, this list of conditions and the following disclaimer.
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED BY THE NETBSD FOUNDATION, INC. AND CONTRIBUTORS
 * ``AS IS'' AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED
 * TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
 * PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL THE FOUNDATION OR CONTRIBUTORS
 * BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR
 * CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
 * POSSIBILITY OF SUCH DAMAGE.
 */

/*
 * Minimal L1E control-plane bring-up derived from NetBSD if_ale.c (v1.44).
 * Reference: NetBSD/src@654655e59c0a07a220db08a3e12954e2dd33b064.
 * Unlike a network driver, this stage never allocates DMA queues or enables
 * TX/RX. The MINIX service must disable bus mastering before entry.
 */
#include <errno.h>
#include <stddef.h>
#include "ale_probe.h"

#define R(reg) io->read32(io->cookie, (reg))
#define W(reg, val) io->write32(io->cookie, (reg), (val))
#define W16(reg, val) io->write16(io->cookie, (reg), (val))
#define WAIT(us) io->delay(io->cookie, (us))

int
ale_match(unsigned int vendor, unsigned int product, unsigned int class,
    unsigned int subclass)
{
    return vendor == ALE_VENDOR && product == ALE_PRODUCT &&
        class == 0x02 && subclass == 0x00;
}

int
ale_bar_valid(uint32_t raw_lo, uint32_t raw_hi, uint32_t base,
    uint32_t size, int io_space)
{
    /* MINIX/i386 may use a 64-bit BAR only when its upper dword is zero. */
    unsigned int type = raw_lo & 6U;
    return !io_space && !(raw_lo & 1U) &&
        (type == 0 || (type == 4 && raw_hi == 0)) &&
        (raw_lo & 0xfffffff0U) == base &&
        base != 0 && size >= ALE_MMIO_MIN &&
        (size & (size - 1U)) == 0 && (base & (size - 1U)) == 0 &&
        size - 1U <= UINT32_MAX - base;
}

/* Return an error, never interpret inaccessible MMIO as a completed poll. */
static int
poll_clear(const struct ale_io *io, uint32_t off, uint32_t mask,
    unsigned int polls, unsigned int delay, uint32_t *last)
{
    uint32_t value;
    unsigned int i;

    for (i = 0; i < polls; ++i) {
        WAIT(delay);
        value = R(off);
        if (value == UINT32_MAX)
            return EIO;
        if ((value & mask) == 0) {
            if (last != NULL)
                *last = value;
            return 0;
        }
    }
    return ETIMEDOUT;
}

static int
clear_bits(const struct ale_io *io, uint32_t off, uint32_t mask)
{
    uint32_t value = R(off);
    if (value == UINT32_MAX)
        return EIO;
    W(off, value & ~mask);
    return 0;
}

/* Read back the same enable fields we clear. A zero idle indication
 * alone does not establish that the engine is disabled, and posted PCIe
 * writes may not have reached a responsive device. */
static const struct {
    uint32_t reg, mask;
} stop_fields[] = {
    { ALE_TXQ_CFG, TXQ_CFG_ENB },
    { ALE_RXQ_CFG, RXQ_CFG_ENB },
    { ALE_DMA_CFG, DMA_CFG_TXCMB_ENB | DMA_CFG_RXCMB_ENB },
    { ALE_MAC_CFG, MAC_CFG_TX_ENB | MAC_CFG_RX_ENB }
};

static int
verify_stopped(const struct ale_io *io)
{
    uint32_t value;
    unsigned int i;
    int error = 0;

    /* Read also flushes the preceding posted MMIO writes on PCIe. */
    if (R(ALE_INTR_MASK) != 0)
        error = EIO;
    for (i = 0; i < sizeof(stop_fields) / sizeof(stop_fields[0]); ++i) {
        value = R(stop_fields[i].reg);
        if (value == UINT32_MAX || (value & stop_fields[i].mask))
            error = EIO;
    }
    return error;
}

int
ale_quiesce(const struct ale_io *io)
{
    int error = 0;
    unsigned int i;

    if (io == NULL || io->read32 == NULL || io->write32 == NULL ||
        io->delay == NULL)
        return EINVAL;
    if (R(ALE_MASTER_CFG) == UINT32_MAX)
        return EIO;

    W(ALE_INTR_MASK, 0);
    W(ALE_INTR_STATUS, UINT32_MAX);
    for (i = 0; i < sizeof(stop_fields) / sizeof(stop_fields[0]); ++i) {
        if (clear_bits(io, stop_fields[i].reg, stop_fields[i].mask))
            error = EIO;
    }
    W(ALE_INTR_STATUS, UINT32_MAX);

    if (verify_stopped(io) != 0)
        error = EIO;
    if (error)
        return error;
    error = poll_clear(io, ALE_IDLE_STATUS, UINT32_MAX, ALE_IDLE_POLLS,
        10, NULL);
    if (error)
        return error;
    /* Do not report success if an engine reappears during the idle poll. */
    return verify_stopped(io);
}

static int
mdio_operation(const struct ale_io *io, unsigned int reg, int read,
    uint16_t *value)
{
    uint32_t command, reply;
    int error;

    if (reg > 31)
        return EINVAL;
    /* Do not overwrite any in-flight operation. */
    error = poll_clear(io, ALE_MDIO, MDIO_OP_EXECUTE | MDIO_OP_BUSY,
        ALE_MDIO_POLLS, 5, NULL);
    if (error)
        return error;
    command = MDIO_OP_EXECUTE | MDIO_SUP_PREAMBLE | MDIO_REG_ADDR(reg);
    command |= read ? MDIO_OP_READ : *value;
    W(ALE_MDIO, command);
    error = poll_clear(io, ALE_MDIO, MDIO_OP_EXECUTE | MDIO_OP_BUSY,
        ALE_MDIO_POLLS, 5, &reply);
    if (!error && read)
        *value = (uint16_t)(reply & MDIO_DATA_MASK);
    return error;
}

static int
phy_reset(const struct ale_io *io)
{
    /* The L1E/AR81xx PHY analog sequence and debug register programming
     * used in NetBSD if_ale.c; propagate every timeout rather than proceeding.
     */
    const uint16_t power = GPHY_CTRL_HIB_EN | GPHY_CTRL_HIB_PULSE |
        GPHY_CTRL_SEL_ANA_RESET | GPHY_CTRL_PHY_PLL_ON;
    static const struct {
        uint16_t address, value;
    } settings[] = {
        { 0x0b, 0xbc00 }, { 0x00, 0x02ef }, { 0x12, 0x4c04 },
        { 0x04, 0x8bbb }, { 0x05, 0x2c46 }
    };
    unsigned int i;
    uint16_t v;
    int error;

    W16(ALE_GPHY_CTRL, power);
    WAIT(1000);
    W16(ALE_GPHY_CTRL, power | GPHY_CTRL_EXT_RESET);
    WAIT(1000);
    for (i = 0; i < sizeof(settings) / sizeof(settings[0]); ++i) {
        v = settings[i].address;
        error = mdio_operation(io, 0x1d, 0, &v);
        if (error)
            return error;
        v = settings[i].value;
        error = mdio_operation(io, 0x1e, 0, &v);
        if (error)
            return error;
    }
    WAIT(1000);
    return 0;
}

static int
controller_reset(const struct ale_io *io)
{
    uint32_t value = R(ALE_PCIE_INIT);
    int error;

    if (value == UINT32_MAX)
        return EIO;
    W(ALE_PCIE_INIT, value | PCIE_INIT_VALUE);
    W(ALE_MASTER_CFG, MASTER_RESET);
    error = poll_clear(io, ALE_MASTER_CFG, MASTER_RESET, ALE_RESET_POLLS,
        10, NULL);
    if (error)
        return error;
    return ale_quiesce(io);
}

static int
read_station_address(const struct ale_io *io, int has_vpd, uint8_t mac[6])
{
    unsigned int i;
    uint32_t lo, hi;
    unsigned int nonzero = 0;
    int error;

    error = clear_bits(io, ALE_SPI_CTRL, SPI_VPD_ENB);
    if (error)
        return error;
    if (has_vpd) {
        hi = R(ALE_TWSI_CTRL);
        if (hi == UINT32_MAX)
            return EIO;
        W(ALE_TWSI_CTRL, hi | TWSI_CTRL_SW_LD_START);
        error = poll_clear(io, ALE_TWSI_CTRL, TWSI_CTRL_SW_LD_START,
            ALE_VPD_POLLS, 1000, NULL);
        if (error)
            return error;
    }
    lo = R(ALE_PAR0);
    hi = R(ALE_PAR1);
    mac[0] = (uint8_t)(hi >> 8);
    mac[1] = (uint8_t)hi;
    for (i = 0; i < 4; ++i)
        mac[i + 2] = (uint8_t)(lo >> ((3U - i) * 8U));
    for (i = 0; i < 6; ++i)
        nonzero |= mac[i];

    /* A zero or multicast/broadcast address is not a valid station MAC. */
    return nonzero && !(mac[0] & 1) ? 0 : EIO;
}

/* Standard PHY ID fields encode the OUI in wire bit order. The
 * Attansic OUI 00:c8:2e is 0x1374 in this representation, as used
 * by NetBSD miidevs.h and the mii_oui decoder. Models below are the
 * four atphy matches in that pinned source (L1, L2, AR8021, AR8035).
 */
static int
is_atphy(uint16_t id1, uint16_t id2)
{
    uint32_t oui = ((uint32_t)id1 << 6) | (id2 >> 10);
    unsigned int model = (id2 >> 4) & 0x3fU;

    return oui == 0x1374U &&
        (model == 1 || model == 2 || model == 4 || model == 7);
}

static int
read_bmsr(const struct ale_io *io, uint16_t *value, uint16_t *latched)
{
    int error;

    /* Link is latch-low. Take a second sample of the current status. */
    if ((error = mdio_operation(io, ALE_MDIO_BMSR, 1, value)) != 0)
        return error;
    if (*value == 0xffffU)
        return EIO;
    if (latched != NULL)
        *latched = *value;
    if ((error = mdio_operation(io, ALE_MDIO_BMSR, 1, value)) != 0)
        return error;
    return *value == 0xffffU ? EIO : 0;
}

/* Copper pause resolution uses the IEEE 802.3 base page bits from
 * NetBSD mii.h and the mii_phy_flowstatus rule in mii_physubr.c, pinned.
 * This only records the negotiated PHY snapshot; no MAC flow control
 * setting is changed or recommended by this probe.
 */
static int
read_pause(const struct ale_io *io, enum ale_pause_state *pause)
{
    uint16_t expansion, local, partner;
    int error;

    *pause = ALE_PAUSE_UNKNOWN;
    if ((error = mdio_operation(io, ALE_MDIO_ANER, 1, &expansion)) != 0)
        return error;
    if (expansion == 0xffffU)
        return EIO;
    if (!(expansion & ALE_ANER_LPAN) || (expansion & ALE_ANER_MLF))
        return 0; /* no qualified autonegotiation partner */
    if ((error = mdio_operation(io, ALE_MDIO_ANAR, 1, &local)) != 0 ||
        (error = mdio_operation(io, ALE_MDIO_ANLPAR, 1, &partner)) != 0)
        return error;
    if (local == 0xffffU || partner == 0xffffU)
        return EIO;
    if ((local & ALE_AN_SELECTOR_MASK) != ALE_AN_CSMA ||
        (partner & ALE_AN_SELECTOR_MASK) != ALE_AN_CSMA ||
        !(partner & ALE_ANLPAR_ACK) ||
        ((local | partner) & ALE_AN_REMOTE_FAULT))
        return 0;

    *pause = ALE_PAUSE_NONE;
    if (local & partner & ALE_AN_PAUSE_SYM)
        *pause = ALE_PAUSE_BOTH;
    else if (local & partner & ALE_AN_PAUSE_ASYM) {
        if (local & ALE_AN_PAUSE_SYM)
            *pause = ALE_PAUSE_RX;
        else if (partner & ALE_AN_PAUSE_SYM)
            *pause = ALE_PAUSE_TX;
    }
    return 0;
}

/* 1000BASE-T timing role is a PHY diagnostic only. The status layout
 * and role bit are from the pinned NetBSD mii.h and atphy_status.
 * Require matching advertised duplex, receiver status and no role fault.
 * The lower idle-error count in GTSR is deliberately not exported.
 */
static int
read_1000t_role(const struct ale_io *io, int full_duplex,
    enum ale_1000t_role *role)
{
    uint16_t control, status;
    int error;

    *role = ALE_1000T_UNKNOWN;
    if ((error = mdio_operation(io, ALE_MDIO_GTCR, 1, &control)) != 0)
        return error;
    if (control == 0xffffU)
        return EIO;
    if ((control & ALE_GTCR_TEST_MASK) ||
        !(control & (full_duplex ? ALE_GTCR_ADV_FDX : ALE_GTCR_ADV_HDX)))
        return 0;

    if ((error = mdio_operation(io, ALE_MDIO_GTSR, 1, &status)) != 0)
        return error;
    if (status == 0xffffU)
        return EIO;

    if ((status & ALE_GTSR_ROLE_FAULT) ||
        !(status & ALE_GTSR_LOCAL_RX_OK) ||
        !(status & ALE_GTSR_REMOTE_RX_OK) ||
        !(status & (full_duplex ? ALE_GTSR_PEER_FDX : ALE_GTSR_PEER_HDX)))
        return 0;

    *role = (status & ALE_GTSR_ROLE_MASTER) ?
        ALE_1000T_MASTER : ALE_1000T_SLAVE;
    return 0;
}

/* Record the static copper media abilities separately from a link
 * status snapshot. Read extended capability status only if the
 * standard BMSR indicates it and this PHY model is recognized and active.
 * Nothing here selects an operating mode or changes an advertisement.
 */
static int
read_phy_caps(const struct ale_io *io, struct ale_info *info)
{
    uint16_t ext;
    int error;

    info->phy_base_caps = info->phy_status & ALE_BMSR_CAPS_MASK;
    info->phy_caps_valid = 1;
    if (!(info->phy_base_caps & ALE_BMSR_EXTSTAT) ||
        !is_atphy(info->phy_id1, info->phy_id2) ||
        (info->phy_control & (ALE_BMCR_RESET | ALE_BMCR_LOOP |
        ALE_BMCR_PDOWN | ALE_BMCR_ISO)))
        return 0;

    error = mdio_operation(io, ALE_MDIO_EXTSR, 1, &ext);
    if (error != 0)
        return error;
    if (ext == 0xffffU)
        return EIO;
    info->phy_ext_caps = ext & ALE_EXTSR_T_MASK;
    info->phy_ext_sampled = 1;
    return 0;
}

static void
clear_media(struct ale_info *info)
{
    info->phy_status = 0;
    info->phy_control = 0;
    info->phy_base_caps = 0;
    info->phy_ext_caps = 0;
    info->phy_caps_valid = 0;
    info->phy_ext_sampled = 0;
    info->media = ALE_MEDIA_UNAVAILABLE;
    info->speed_mbps = 0;
    info->full_duplex = 0;
    info->pause = ALE_PAUSE_UNKNOWN;
    info->role_1000t = ALE_1000T_UNKNOWN;
}

/* Qualify a diagnostic PHY media sample, never change advertisements,
 * restart negotiation, configure the MAC or enable data transfer.
 */
static int
read_media(const struct ale_io *io, struct ale_info *info)
{
    uint16_t ssr, latched, current_ssr, current_control;
    enum ale_pause_state pause = ALE_PAUSE_NOT_APPLICABLE;
    enum ale_1000t_role role = ALE_1000T_NOT_APPLICABLE;
    unsigned int speed;
    int error;

    clear_media(info);
    if ((error = read_bmsr(io, &info->phy_status, NULL)) != 0 ||
        (error = mdio_operation(io, ALE_MDIO_BMCR, 1,
            &info->phy_control)) != 0)
        return error;
    if (info->phy_control == 0xffffU)
        return EIO;
    if ((error = read_phy_caps(io, info)) != 0)
        return error;

    if (info->phy_control & (ALE_BMCR_RESET | ALE_BMCR_LOOP |
        ALE_BMCR_PDOWN | ALE_BMCR_ISO)) {
        info->media = ALE_MEDIA_INACTIVE;
        return 0;
    }
    if (!(info->phy_status & ALE_BMSR_LINK)) {
        info->media = ALE_MEDIA_DOWN;
        return 0;
    }
    info->media = ALE_MEDIA_UNRESOLVED;
    if ((info->phy_control & ALE_BMCR_AUTOEN) &&
        ((info->phy_control & ALE_BMCR_STARTNEG) ||
        !(info->phy_status & ALE_BMSR_ACOMP)))
        return 0;
    if (!is_atphy(info->phy_id1, info->phy_id2)) {
        info->media = ALE_MEDIA_UNKNOWN_PHY;
        return 0;
    }
    if ((error = mdio_operation(io, ALE_MDIO_ATPHY_SSR, 1, &ssr)) != 0)
        return error;
    if (ssr == 0xffffU)
        return EIO;
    if (!(ssr & ALE_ATPHY_SSR_RESOLVED))
        return 0;
    switch (ssr & ALE_ATPHY_SSR_SPEED_MASK) {
    case ALE_ATPHY_SSR_10: speed = 10; break;
    case ALE_ATPHY_SSR_100: speed = 100; break;
    case ALE_ATPHY_SSR_1000: speed = 1000; break;
    default: return 0;
    }

    /* Pause resolution applies only to full-duplex autonegotiation.
     * Sample the standard advertisement registers without changing them.
     */
    if ((ssr & ALE_ATPHY_SSR_DUPLEX) &&
        (info->phy_control & ALE_BMCR_AUTOEN)) {
        error = read_pause(io, &pause);
        if (error != 0)
            return error;
    }

    /* The Gigabit timing role only applies to a known copper 1000BASE-T
     * autonegotiated sample. Use the existing opt-in MDIO read path.
     */
    if (speed == 1000 && (info->phy_control & ALE_BMCR_AUTOEN)) {
        error = read_1000t_role(io, !!(ssr & ALE_ATPHY_SSR_DUPLEX), &role);
        if (error != 0)
            return error;
    }

    /* Recheck negotiated status, control and current link after the
     * additional reads. Do not publish stale speed, duplex, pause or role if
     * negotiation changes while the probe is collecting the sample.
     * Both final BMSR reads must still show completion when using
     * autonegotiation, even if the physical link never appears down.
     */
    if ((error = mdio_operation(io, ALE_MDIO_ATPHY_SSR, 1,
        &current_ssr)) != 0 ||
        (error = mdio_operation(io, ALE_MDIO_BMCR, 1,
        &current_control)) != 0 ||
        (error = read_bmsr(io, &info->phy_status, &latched)) != 0)
        return error;
    if (current_ssr == 0xffffU || current_control == 0xffffU)
        return EIO;
    /* Static capabilities should not change between status samples.
     * Withhold mismatched capability metadata rather than claim a mode.
     */
    if ((info->phy_status & ALE_BMSR_CAPS_MASK) != info->phy_base_caps ||
        (latched & ALE_BMSR_CAPS_MASK) != info->phy_base_caps) {
        info->phy_caps_valid = 0;
        info->phy_ext_sampled = 0;
        info->phy_base_caps = 0;
        info->phy_ext_caps = 0;
    }
    if (!(info->phy_status & ALE_BMSR_LINK)) {
        info->phy_control = current_control;
        info->media = ALE_MEDIA_DOWN;
        return 0;
    }
    if (current_control != info->phy_control ||
        ((current_ssr ^ ssr) & (ALE_ATPHY_SSR_RESOLVED |
        ALE_ATPHY_SSR_DUPLEX | ALE_ATPHY_SSR_SPEED_MASK)) ||
        !(latched & ALE_BMSR_LINK) ||
        ((info->phy_control & ALE_BMCR_AUTOEN) &&
        (!(latched & ALE_BMSR_ACOMP) ||
        !(info->phy_status & ALE_BMSR_ACOMP)))) {
        info->phy_control = current_control;
        return 0;
    }

    info->media = ALE_MEDIA_RESOLVED;
    info->speed_mbps = speed;
    info->full_duplex = !!(ssr & ALE_ATPHY_SSR_DUPLEX);
    info->pause = pause;
    info->role_1000t = role;
    return 0;
}

/* Keep link notifications independent from individual status/capability
 * register changes. Only qualified resolved media describes an up link.
 */
static enum ale_link_event
link_event(const struct ale_info *before, const struct ale_info *after)
{
    if (before->media != ALE_MEDIA_RESOLVED &&
        after->media == ALE_MEDIA_RESOLVED)
        return ALE_LINK_UP;
    if (before->media == ALE_MEDIA_RESOLVED &&
        after->media != ALE_MEDIA_RESOLVED)
        return ALE_LINK_DOWN;
    if (before->media != after->media ||
        (after->media == ALE_MEDIA_RESOLVED &&
        (before->speed_mbps != after->speed_mbps ||
        before->full_duplex != after->full_duplex ||
        before->pause != after->pause ||
        before->role_1000t != after->role_1000t)))
        return ALE_LINK_CHANGED;
    return ALE_LINK_UNCHANGED;
}

static int
check_phy_identity(const struct ale_io *io, const struct ale_info *info)
{
    uint16_t id1, id2;
    int error;

    if ((error = mdio_operation(io, ALE_MDIO_PHYID1, 1, &id1)) != 0 ||
        (error = mdio_operation(io, ALE_MDIO_PHYID2, 1, &id2)) != 0)
        return error;
    if (id1 != info->phy_id1 || id2 != info->phy_id2)
        return EIO;
    return 0;
}

int
ale_media_refresh(const struct ale_io *io, struct ale_info *info,
    enum ale_link_event *event)
{
    struct ale_info result;
    int error;

    if (io == NULL || io->read32 == NULL || io->write32 == NULL ||
        io->delay == NULL || info == NULL || event == NULL ||
        (info->phy_id1 == 0 && info->phy_id2 == 0) ||
        (info->phy_id1 == 0xffffU && info->phy_id2 == 0xffffU))
        return EINVAL;

    /* A refresh never resets a controller, changes PHY configuration or
     * enables data transfer. Check the captured PHY ID values before and
     * after sampling, and never keep resolved data from a failed sample.
     * These IDs are model identifiers, not a physical lifetime token.
     */
    result = *info;
    error = check_phy_identity(io, &result);
    if (error == 0)
        error = read_media(io, &result);
    if (error == 0)
        error = check_phy_identity(io, &result);
    if (error != 0)
        clear_media(&result);
    *event = link_event(info, &result);
    *info = result;
    return error;
}

int
ale_probe_hw(const struct ale_io *io, unsigned int revision, int has_vpd,
    struct ale_info *info)
{
    struct ale_info result = {0};
    uint32_t v;
    int error;

    if (io == NULL || io->read32 == NULL || io->write32 == NULL ||
        io->write16 == NULL || io->delay == NULL || info == NULL)
        return EINVAL;
    /* Avoid any writes to a missing/uninitialized controller. */
    v = R(ALE_MASTER_CFG);
    if (v == UINT32_MAX || R(ALE_SRAM_RX_FIFO_LEN) == UINT32_MAX ||
        R(ALE_SRAM_TX_FIFO_LEN) == UINT32_MAX)
        return EIO;
    if ((error = ale_quiesce(io)) != 0 ||
        (error = phy_reset(io)) != 0 ||
        (error = controller_reset(io)) != 0)
        return error;

    v = R(ALE_MASTER_CFG);
    if (v == UINT32_MAX)
        return EIO;
    result.chip = (uint16_t)(v >> MASTER_CHIP_REV_SHIFT);
    result.rx_fifo = R(ALE_SRAM_RX_FIFO_LEN);
    result.tx_fifo = R(ALE_SRAM_TX_FIFO_LEN);
    v = R(ALE_PHY_STATUS);
    if (result.rx_fifo == UINT32_MAX || result.tx_fifo == UINT32_MAX ||
        v == UINT32_MAX)
        return EIO;
    result.gigabit_variant = revision < 0xf0 && (v & PHY_STATUS_100M) != 0;
    if ((error = read_station_address(io, has_vpd, result.mac)) != 0 ||
        (error = mdio_operation(io, ALE_MDIO_PHYID1, 1, &result.phy_id1)) != 0 ||
        (error = mdio_operation(io, ALE_MDIO_PHYID2, 1, &result.phy_id2)) != 0)
        return error;
    if ((result.phy_id1 == 0 && result.phy_id2 == 0) ||
        (result.phy_id1 == 0xffff && result.phy_id2 == 0xffff))
        return EIO;
    if ((error = read_media(io, &result)) != 0)
        return error;
    *info = result;
    return 0;
}
