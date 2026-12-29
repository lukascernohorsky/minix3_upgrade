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

/* CPU-only queue geometry based on NetBSD if_alereg.h/if_ale.c.
 * Pinned source: NetBSD/src@654655e59c0a07a220db08a3e12954e2dd33b064.
 * No hardware descriptors, addresses, hardware ownership or DMA here.
 */
#ifndef MINIX_ALE_QUEUE_H
#define MINIX_ALE_QUEUE_H

#include <stdint.h>

#define ALE_PLAN_TX_DEFAULT 256U
#define ALE_PLAN_TX_MIN 32U
#define ALE_PLAN_TX_MAX 1020U
#define ALE_PLAN_TX_DESC_BYTES 16U
#define ALE_PLAN_TX_ALIGN 8U
#define ALE_PLAN_TX_MAX_SEGMENTS 32U /* software scatter/gather limit */
#define ALE_PLAN_RX_PAGES 2U
#define ALE_PLAN_RX_ALIGN 32U
#define ALE_PLAN_RX_FRAMES 128U
#define ALE_PLAN_RX_STATUS_BYTES 16U /* four 32-bit status words, sizing only */
#define ALE_PLAN_MIN_FRAME 64U
#define ALE_PLAN_FCS_BYTES 4U
#define ALE_PLAN_MAX_FRAME 1522U /* tagged standard Ethernet, FCS included */
#define ALE_PLAN_CMB_BYTES 4U
#define ALE_PLAN_CMB_ALIGN 32U

/* Sizes only, not a physical allocation/map or hardware-ready layout.
 * The RX hardware-visible page size and its backing tail are distinct.
 */
struct ale_queue_plan {
    uint32_t tx_entries;
    uint32_t tx_usable_entries;
    uint32_t tx_ring_bytes;
    uint32_t tx_align;
    uint32_t tx_max_segments;
    uint32_t rx_pages;
    uint32_t rx_page_bytes;
    uint32_t rx_backing_bytes;
    uint32_t rx_align;
    uint32_t rx_max_record_bytes;
    uint32_t cmb_bytes;
    uint32_t cmb_align;
};

/* Pure CPU bookkeeping for future serialized software queue operations.
 * One ring entry remains empty. No value is read from the NIC here.
 */
struct ale_tx_cursor {
    uint32_t entries;
    uint32_t producer;
    uint32_t consumer;
    uint32_t pending;
};

/* Ordered software packet metadata, nothing allocated on the device.
 * The queue contains only per-packet slot counts, not data or addresses.
 * Initialize once and use through these serialized CPU operations.
 */
struct ale_tx_packets {
    struct ale_tx_cursor cursor;
    uint32_t first;
    uint32_t packets;
    uint8_t slots[ALE_PLAN_TX_MAX];
};

/* CPU-only result of retiring whole packet metadata records. */
struct ale_tx_retire_result {
    uint32_t packets;
    uint32_t slots;
};

/* Pure CPU planning of standard frame record geometry. No descriptor
 * parsing, memory access, ownership transition or page recycling.
 */
struct ale_rx_record_plan {
    uint32_t record_offset;
    uint32_t frame_offset;
    uint32_t frame_bytes;
    uint32_t frame_no_fcs_bytes;
    uint32_t occupied_bytes;
    uint32_t next_offset;
    int page_end;
};

struct ale_rx_page_cursor {
    uint32_t page; /* logical page label, never a device address */
    uint32_t next_offset;
    int finished;
};

/* Ordered software accounting across the two logical RX page labels.
 * A finished cursor stays finished until explicitly reinitialized
 * while inactive. Neither operation grants or releases device ownership.
 */
struct ale_rx_page_pair {
    struct ale_rx_page_cursor pages[ALE_PLAN_RX_PAGES];
    uint32_t active;
};

struct ale_rx_pair_step {
    uint32_t page;
    struct ale_rx_record_plan record;
};

int ale_queue_plan_make(uint32_t, struct ale_queue_plan *);
int ale_tx_cursor_init(uint32_t, struct ale_tx_cursor *);
int ale_tx_cursor_reserve(struct ale_tx_cursor *, uint32_t);
int ale_tx_cursor_retire(struct ale_tx_cursor *, uint32_t);

int ale_tx_packets_init(uint32_t, struct ale_tx_packets *);
int ale_tx_packets_push(struct ale_tx_packets *, uint32_t);
int ale_tx_packets_peek(const struct ale_tx_packets *, uint32_t *);
int ale_tx_packets_pop(struct ale_tx_packets *, uint32_t *);
/* budget is a qualified software prefix count from the present cursor,
 * not a raw device index or a delta from a preceding call.
 */
int ale_tx_packets_retire_prefix(struct ale_tx_packets *, uint32_t,
    struct ale_tx_retire_result *);

int ale_rx_record_plan_make(uint32_t, uint32_t, struct ale_rx_record_plan *);
int ale_rx_page_cursor_init(uint32_t, struct ale_rx_page_cursor *);
int ale_rx_page_cursor_advance(struct ale_rx_page_cursor *, uint32_t,
    struct ale_rx_record_plan *);

int ale_rx_pair_init(struct ale_rx_page_pair *);
int ale_rx_pair_valid(const struct ale_rx_page_pair *);
/* Discard is 0 for ordinary frame geometry, 1 for a separately qualified
 * dropped status record (may be shorter than 64 bytes; copy length zero). */
int ale_rx_pair_advance_qualified(struct ale_rx_page_pair *, uint32_t, int,
    struct ale_rx_pair_step *);
int ale_rx_pair_advance(struct ale_rx_page_pair *, uint32_t,
    struct ale_rx_pair_step *);
int ale_rx_pair_select_next(struct ale_rx_page_pair *);
int ale_rx_pair_reinit_inactive(struct ale_rx_page_pair *, uint32_t);

#endif
