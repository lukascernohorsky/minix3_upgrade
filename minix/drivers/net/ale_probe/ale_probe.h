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

/*
 * Copyright (c) 1997 Manuel Bouyer.  All rights reserved.
 *
 * Modification to match BSD/OS 3.0 MII interface by Jason R. Thorpe,
 * Numerical Aerospace Simulation Facility, NASA Ames Research Center.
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
 * THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS OR
 * IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES
 * OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED.
 * IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY DIRECT, INDIRECT,
 * INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT
 * NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
 * DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
 * THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF
 * THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

/* Register subset from NetBSD if_alereg.h, revision 1.4.
 * Upstream: NetBSD/src@654655e59c0a07a220db08a3e12954e2dd33b064
 */
#ifndef MINIX_ALE_PROBE_H
#define MINIX_ALE_PROBE_H
#include <stdint.h>

#define ALE_VENDOR 0x1969U
#define ALE_PRODUCT 0x1026U
#define ALE_MMIO_MIN 0x1608U
#define ALE_SPI_CTRL 0x0200U
#define SPI_VPD_ENB 0x00002000U
#define ALE_TWSI_CTRL 0x0218U
#define TWSI_CTRL_SW_LD_START 0x00000800U
#define ALE_PCIE_INIT 0x1008U
#define PCIE_INIT_VALUE 0x8000U
#define ALE_MASTER_CFG 0x1400U
#define MASTER_RESET 0x00000001U
#define MASTER_CHIP_REV_SHIFT 16
#define ALE_GPHY_CTRL 0x140cU
#define GPHY_CTRL_EXT_RESET 0x0001U
#define GPHY_CTRL_HIB_EN 0x0400U
#define GPHY_CTRL_HIB_PULSE 0x0800U
#define GPHY_CTRL_SEL_ANA_RESET 0x1000U
#define GPHY_CTRL_PHY_PLL_ON 0x2000U
#define ALE_IDLE_STATUS 0x1410U
#define ALE_MDIO 0x1414U
#define MDIO_DATA_MASK 0x0000ffffU
#define MDIO_OP_READ 0x00200000U
#define MDIO_SUP_PREAMBLE 0x00400000U
#define MDIO_OP_EXECUTE 0x00800000U
#define MDIO_OP_BUSY 0x08000000U
#define MDIO_REG_ADDR(reg) ((uint32_t)(reg) << 16)
#define ALE_PHY_STATUS 0x1418U
#define PHY_STATUS_100M 0x00020000U
#define ALE_MAC_CFG 0x1480U
#define MAC_CFG_TX_ENB 0x00000001U
#define MAC_CFG_RX_ENB 0x00000002U
#define ALE_PAR0 0x1488U
#define ALE_PAR1 0x148cU
#define ALE_SRAM_RX_FIFO_LEN 0x1524U
#define ALE_SRAM_TX_FIFO_LEN 0x152cU
#define ALE_TXQ_CFG 0x1580U
#define TXQ_CFG_ENB 0x00000020U
#define ALE_RXQ_CFG 0x15a0U
#define RXQ_CFG_ENB 0x80000000U
#define ALE_DMA_CFG 0x15c0U
#define DMA_CFG_TXCMB_ENB 0x00100000U
#define DMA_CFG_RXCMB_ENB 0x00200000U
#define ALE_INTR_STATUS 0x1600U
#define ALE_INTR_MASK 0x1604U

#define ALE_MDIO_BMCR 0U
#define ALE_MDIO_BMSR 1U
#define ALE_MDIO_PHYID1 2U
#define ALE_MDIO_PHYID2 3U
#define ALE_MDIO_ANAR 4U
#define ALE_MDIO_ANLPAR 5U
#define ALE_MDIO_ANER 6U
#define ALE_MDIO_GTCR 9U
#define ALE_MDIO_GTSR 10U
#define ALE_MDIO_EXTSR 15U
#define ALE_BMCR_RESET 0x8000U
#define ALE_BMCR_LOOP 0x4000U
#define ALE_BMCR_AUTOEN 0x1000U
#define ALE_BMCR_PDOWN 0x0800U
#define ALE_BMCR_ISO 0x0400U
#define ALE_BMCR_STARTNEG 0x0200U
#define ALE_BMCR_FDX 0x0100U
#define ALE_BMSR_LINK 0x0004U
#define ALE_BMSR_ACOMP 0x0020U

/* Standard copper PHY media capability bits, NetBSD mii.h.
 * These are abilities, not current advertisements or a working MAC.
 */
#define ALE_BMSR_100T4 0x8000U
#define ALE_BMSR_100TXFDX 0x4000U
#define ALE_BMSR_100TXHDX 0x2000U
#define ALE_BMSR_10TFDX 0x1000U
#define ALE_BMSR_10THDX 0x0800U
#define ALE_BMSR_100T2FDX 0x0400U
#define ALE_BMSR_100T2HDX 0x0200U
#define ALE_BMSR_EXTSTAT 0x0100U
#define ALE_BMSR_ANEG 0x0008U
#define ALE_BMSR_CAPS_MASK 0xff08U
#define ALE_EXTSR_1000TFDX 0x2000U
#define ALE_EXTSR_1000THDX 0x1000U
#define ALE_EXTSR_T_MASK (ALE_EXTSR_1000TFDX | ALE_EXTSR_1000THDX)

/* IEEE 802.3 copper base-page fields, NetBSD mii.h. */
#define ALE_AN_SELECTOR_MASK 0x001fU
#define ALE_AN_CSMA 0x0001U
#define ALE_AN_PAUSE_SYM 0x0400U
#define ALE_AN_PAUSE_ASYM 0x0800U
#define ALE_AN_REMOTE_FAULT 0x2000U
#define ALE_ANLPAR_ACK 0x4000U
#define ALE_ANER_LPAN 0x0001U
#define ALE_ANER_MLF 0x0010U

/* Copper Gigabit status subset, NetBSD mii.h. No test-mode programming. */
#define ALE_GTCR_TEST_MASK 0xe000U
#define ALE_GTCR_ADV_FDX 0x0200U
#define ALE_GTCR_ADV_HDX 0x0100U
#define ALE_GTSR_ROLE_FAULT 0x8000U
#define ALE_GTSR_ROLE_MASTER 0x4000U
#define ALE_GTSR_LOCAL_RX_OK 0x2000U
#define ALE_GTSR_REMOTE_RX_OK 0x1000U
#define ALE_GTSR_PEER_FDX 0x0800U
#define ALE_GTSR_PEER_HDX 0x0400U

/* PHY register subset from NetBSD atphy.c v1.32, same pinned source.
 * Read only after matching the PHY identity, not merely the PCI ID.
 */
#define ALE_MDIO_ATPHY_SSR 0x11U
#define ALE_ATPHY_SSR_RESOLVED 0x0800U
#define ALE_ATPHY_SSR_DUPLEX 0x2000U
#define ALE_ATPHY_SSR_SPEED_MASK 0xc000U
#define ALE_ATPHY_SSR_10 0x0000U
#define ALE_ATPHY_SSR_100 0x4000U
#define ALE_ATPHY_SSR_1000 0x8000U
#define ALE_RESET_POLLS 100U
#define ALE_IDLE_POLLS 1000U
#define ALE_MDIO_POLLS 1000U
#define ALE_VPD_POLLS 100U

/* Return native errno values, never touch PCI DMA or register an IRQ. */
struct ale_io {
    void *cookie;
    uint32_t (*read32)(void *, uint32_t);
    void (*write32)(void *, uint32_t, uint32_t);
    void (*write16)(void *, uint32_t, uint16_t);
    void (*delay)(void *, unsigned int);
};

enum ale_media_state {
    ALE_MEDIA_DOWN,
    ALE_MEDIA_INACTIVE,
    ALE_MEDIA_UNRESOLVED,
    ALE_MEDIA_UNKNOWN_PHY,
    ALE_MEDIA_RESOLVED,
    ALE_MEDIA_UNAVAILABLE /* sample failed; no current link information */
};

/* A resolved-link observation, not an instruction to enable the MAC. */
enum ale_link_event {
    ALE_LINK_UNCHANGED,
    ALE_LINK_UP,
    ALE_LINK_DOWN,
    ALE_LINK_CHANGED
};

/* Diagnostic negotiation result; never take this as MAC configuration. */
enum ale_pause_state {
    ALE_PAUSE_UNKNOWN,
    ALE_PAUSE_NOT_APPLICABLE,
    ALE_PAUSE_NONE,
    ALE_PAUSE_RX,
    ALE_PAUSE_TX,
    ALE_PAUSE_BOTH
};

/* Diagnostic 1000BASE-T timing role, not an instruction to the MAC. */
enum ale_1000t_role {
    ALE_1000T_UNKNOWN,
    ALE_1000T_NOT_APPLICABLE,
    ALE_1000T_MASTER,
    ALE_1000T_SLAVE
};

struct ale_info {
    uint8_t mac[6];
    uint16_t chip;
    uint16_t phy_id1;
    uint16_t phy_id2;
    uint16_t phy_status;
    uint16_t phy_control;
    uint16_t phy_base_caps;
    uint16_t phy_ext_caps;
    int phy_caps_valid;
    int phy_ext_sampled;
    enum ale_media_state media;
    unsigned int speed_mbps; /* zero unless media == ALE_MEDIA_RESOLVED */
    int full_duplex;
    enum ale_pause_state pause;
    enum ale_1000t_role role_1000t;
    uint32_t rx_fifo;
    uint32_t tx_fifo;
    int gigabit_variant;
};

int ale_match(unsigned int vendor, unsigned int product, unsigned int class,
    unsigned int subclass);
int ale_bar_valid(uint32_t raw_lo, uint32_t raw_hi, uint32_t base,
    uint32_t size, int io_space);
int ale_quiesce(const struct ale_io *);
int ale_probe_hw(const struct ale_io *, unsigned int pci_revision, int has_vpd,
    struct ale_info *);
/* Repeat a diagnostic media sample for a previously identified PHY only.
 * The caller must serialize MDIO operations and retain its independently
 * qualified device mapping/lifetime. Matching PHY model IDs do not prove
 * that a controller has not been reset or an identical PHY replaced.
 * On an attempted I/O failure: preserve identity, clear media information,
 * return the errno, and report a lost resolved link at most once.
 */
int ale_media_refresh(const struct ale_io *, struct ale_info *,
    enum ale_link_event *);

#endif
