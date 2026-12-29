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

/* TX descriptor byte layout and consumer rules from NetBSD if_alereg.h
 * v1.4 and if_ale.c v1.44 at 654655e59c0a07a220db08a3e12954e2dd33b064.
 * CPU-only staging and completion accounting. No DMA memory, doorbell,
 * buffer release or device ownership is accessed by these routines.
 */
#ifndef MINIX_ALE_TX_WIRE_H
#define MINIX_ALE_TX_WIRE_H
#include <stddef.h>
#include "ale_queue.h"

#define ALE_TX_WIRE_LENGTH_MASK 0x3fffU
#define ALE_TX_WIRE_EOP 0x00000001U
#define ALE_TX_WIRE_CONS_MASK 0x03ffU
#define ALE_TX_WIRE_GUARD 3U /* NetBSD requires pending+nsegs < entries-2 */
#define ALE_TX_WIRE_MIN_FRAME 14U /* Ethernet header, before automatic pad */
#define ALE_TX_WIRE_MAX_FRAME (ALE_PLAN_MAX_FRAME - ALE_PLAN_FCS_BYTES)

/* Already independently qualified scatter/gather addresses and lengths.
 * The driver must validate DMA ownership and mapping separately. */
struct ale_tx_segment {
    uint64_t address;
    uint32_t length;
};

/* Dedicated CPU staging buffer; never point this at a live DMA ring. */
struct ale_tx_wire_batch {
    uint64_t ticket; /* unique within this initialized flow */
    uint32_t count;
    uint32_t packet_bytes;
    uint32_t index[ALE_PLAN_TX_MAX_SEGMENTS];
    uint8_t bytes[ALE_PLAN_TX_MAX_SEGMENTS][ALE_PLAN_TX_DESC_BYTES];
};

struct ale_tx_flow {
    struct ale_tx_packets packets;
    uint64_t next_ticket, publish_ticket;
    uint32_t published_slots, published_packets;
    /* Progress into the first not-fully-completed packet, counted from
     * the present software consumer. Do not lose partial progression. */
    uint32_t observed;
};

int ale_tx_flow_init(uint32_t, struct ale_tx_flow *);
/* Serialize ordinary frames into a CPU staging batch and admit packet
 * metadata atomically. No offload, VLAN insertion or TSO. The eventual
 * bus binder must serialize reservation, hardware publication and
 * completion. Unpublished reservations cannot be retired.
 * On publication failure, quarantine/reset ownership outside this core. */
int ale_tx_flow_admit(struct ale_tx_flow *, const struct ale_tx_segment *,
    uint32_t, struct ale_tx_wire_batch *);
/* Confirm the oldest staged batch only AFTER the bus binder verified
 * publication. This is a CPU acknowledgment, not a hardware doorbell.
 * Ordered, non-reused tickets reject stale or duplicate acknowledgments. */
int ale_tx_flow_publish_verified(struct ale_tx_flow *, const struct ale_tx_wire_batch *);
/* Inputs are independently synchronized, stable device-index samples:
 * a CPU-owned 4-byte little-endian TX CMB copy, or an MMIO consumer
 * register value (not a raw pointer). Only retire whole packet metadata;
 * success never gives permission to free actual DMA memory. */
int ale_tx_flow_complete_cmb(struct ale_tx_flow *, const uint8_t *, size_t,
    struct ale_tx_retire_result *);
int ale_tx_flow_complete_mmio(struct ale_tx_flow *, uint16_t,
    struct ale_tx_retire_result *);
#endif
