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

/* RRS (receive return status) wire layout and page rules from NetBSD
 * if_alereg.h v1.4 and if_ale.c v1.44 at
 * 654655e59c0a07a220db08a3e12954e2dd33b064.
 * CPU-owned synchronized snapshots only, never raw live DMA memory.
 */
#ifndef MINIX_ALE_RX_WIRE_H
#define MINIX_ALE_RX_WIRE_H
#include <stddef.h>
#include "ale_queue.h"

#define ALE_RX_WIRE_LEN_MASK 0x3fff0000U
#define ALE_RX_WIRE_LEN_SHIFT 16U
#define ALE_RX_WIRE_VLAN 0x00000100U
#define ALE_RX_WIRE_ERROR 0x00000200U
#define ALE_RX_WIRE_CRC 0x00010000U
#define ALE_RX_WIRE_CODE 0x00020000U
#define ALE_RX_WIRE_DRIBBLE 0x00040000U
#define ALE_RX_WIRE_RUNT 0x00080000U
#define ALE_RX_WIRE_OFLOW 0x00100000U
#define ALE_RX_WIRE_TRUNC 0x00200000U
#define ALE_RX_WIRE_IPCSUM_NOK 0x00400000U
#define ALE_RX_WIRE_TCP_UDPCSUM_NOK 0x00800000U
#define ALE_RX_WIRE_LENGTH_NOK 0x01000000U
#define ALE_RX_WIRE_FATAL (ALE_RX_WIRE_CRC | ALE_RX_WIRE_CODE | \
    ALE_RX_WIRE_DRIBBLE | ALE_RX_WIRE_RUNT | ALE_RX_WIRE_OFLOW | ALE_RX_WIRE_TRUNC)
#define ALE_RX_WIRE_SOFT_ERROR (ALE_RX_WIRE_IPCSUM_NOK | \
    ALE_RX_WIRE_TCP_UDPCSUM_NOK | ALE_RX_WIRE_LENGTH_NOK)

enum ale_rx_wire_disposition {
    ALE_RX_WIRE_DELIVER,
    ALE_RX_WIRE_DROP_LINK_ERROR,
    ALE_RX_WIRE_DROP_VLAN_METADATA,
    ALE_RX_WIRE_DROP_UNKNOWN_ERROR
};

/* Published page ticket plus offset and sequence identify a record once
 * within this initialized flow. Raw checksum/VLAN metadata are diagnostics,
 * never trusted hardware offload results. No packet data stored here. */
struct ale_rx_wire_record {
    uint64_t ticket;
    struct ale_rx_pair_step step;
    uint32_t flags;
    uint16_t sequence;
    uint16_t checksum_raw;
    uint16_t vlan_raw;
    enum ale_rx_wire_disposition disposition;
};

struct ale_rx_wire_page {
    uint64_t ticket;
    uint32_t producer;
    int published;
};

struct ale_rx_flow {
    struct ale_rx_page_pair pair;
    struct ale_rx_wire_page pages[ALE_PLAN_RX_PAGES];
    struct ale_rx_wire_record pending;
    uint64_t next_ticket;
    uint16_t expected_sequence;
    int pending_valid;
};

/* Only initialize fresh storage. Reset of a previously initialized flow
 * must preserve ticket progression, below. */
int ale_rx_flow_init(struct ale_rx_flow *, uint16_t);
/* After separately verified whole-controller reset and ownership/lifetime
 * confirmation, invalidate all pending metadata without reusing tickets.
 * Does not perform a controller reset or any hardware/ownership operation. */
int ale_rx_flow_reset_verified(struct ale_rx_flow *, uint16_t);
/* Prepare an initial page. Caller separately validates mapping, sync and
 * actual publication; tickets are never reused within an initialized flow. */
int ale_rx_flow_prepare_page(struct ale_rx_flow *, uint32_t, uint64_t *);
int ale_rx_flow_publish_verified(struct ale_rx_flow *, uint32_t, uint64_t);
/* Page snapshot is a CPU-owned stable byte copy paired with the separate
 * four-byte producer CMB snapshot. EAGAIN may retain a newly observed
 * monotonic producer, but does not publish a record or advance sequence.
 * A returned record is pending until explicitly retired after copy/drop. */
int ale_rx_flow_peek(struct ale_rx_flow *, uint32_t, uint64_t,
    const uint8_t *, size_t, const uint8_t *, size_t,
    struct ale_rx_wire_record *);
int ale_rx_flow_retire(struct ale_rx_flow *, const struct ale_rx_wire_record *);
int ale_rx_flow_select_next(struct ale_rx_flow *);
/* Only after independent inactive-page ownership/lifetime confirmation.
 * Returns a new staged ticket, does not clear mailbox, free or write DMA,
 * or make the page valid in hardware. Verified reset also preserves ticket progression. */
int ale_rx_flow_recycle_verified(struct ale_rx_flow *, uint32_t,
    uint64_t, uint64_t *);
#endif
