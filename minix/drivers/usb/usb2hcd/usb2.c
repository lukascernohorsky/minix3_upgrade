/*
 * Controller bring-up, using the EHCI and UHCI register definitions from
 * NetBSD 11 (sys/dev/usb/{ehci,uhci}reg.h, sys/dev/pci/{ehci,uhci}_pci.c,
 * revision 654655e59c0a07a220db08a3e12954e2dd33b064).  No NetBSD kernel
 * interfaces are imported: MINIX supplies PCI, mapped registers and delays.
 *
 * Copyright (c) 1998, 2001, 2004 The NetBSD Foundation, Inc.
 * All rights reserved.
 *
 * This code is derived from software contributed to The NetBSD Foundation
 * by Lennart Augustsson (lennart@augustsson.net).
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

#include "usb2.h"

#define PCI_CMD 0x04
#define PCI_CMD_MASTER 0x04U
#define UHCI_LEGSUP 0xc0
#define UHCI_LEGACY_ENABLES 0x20b0U

#define EHCI_CAP_HCS 0x04
#define EHCI_CAP_HCC 0x08
#define EHCI_CMD 0x00
#define EHCI_STS 0x04
#define EHCI_INTR 0x08
#define EHCI_PORTSC 0x44
#define EHCI_CMD_RS 0x01U
#define EHCI_CMD_RESET 0x02U
#define EHCI_CMD_PSE 0x10U
#define EHCI_CMD_ASE 0x20U
#define EHCI_STS_HALTED 0x1000U
#define EHCI_STS_W1C 0x3fU
#define EHCI_PORT_OWNER 0x2000U
#define EHCI_LEGACY_CAP_ID 1U
#define EHCI_BIOS_OWNED 0x00010000U
#define EHCI_OS_OWNED 0x01000000U
#define EHCI_SMI_ENABLES 0xe011U

#define UHCI_CMD 0x00
#define UHCI_STS 0x02
#define UHCI_INTR 0x04
#define UHCI_PORTSC 0x10
#define UHCI_CMD_RS 0x01U
#define UHCI_CMD_RESET 0x02U
#define UHCI_STS_HALTED 0x20U
#define UHCI_STS_W1C 0x1fU
#define UHCI_PORT_VALID 0x80U
#define PORT_CONNECTED 0x01U
#define PORT_ENABLED 0x04U
#define HALT_MS 100U
#define RESET_MS 500U
#define HANDOFF_MS 1000U

enum usb2_kind
usb2_match(uint16_t vendor, uint16_t device, uint32_t class_code)
{
	/* Restrict the first hardware stage to ICH7 (Eee PC 1000H), the QEMU
	 * ICH9 and PIIX companion controllers. Unknown devices are untouched. */
	if (vendor != 0x8086)
		return USB2_NONE;
	if (class_code == 0x0c0320 &&
	    (device == 0x27cc || device == 0x293a || device == 0x293c))
		return USB2_EHCI;
	if (class_code == 0x0c0300 &&
	    ((device >= 0x27c8 && device <= 0x27cb) ||
	     (device >= 0x2934 && device <= 0x2939) ||
	     device == 0x7020 || device == 0x7112))
		return USB2_UHCI;
	return USB2_NONE;
}

int
usb2_valid_bar(enum usb2_kind kind, uint32_t base, uint32_t size, int io)
{
	if (!base || !size || base > UINT32_MAX - (size - 1) ||
	    (size & (size - 1)) || (base & (size - 1)))
		return 0;
	if (kind == USB2_UHCI)
		return io && size >= 0x20 && size <= 0x100 &&
		    base >= 0x100 && base <= 0x10000U - size;
	if (kind == USB2_EHCI)
		return !io && size >= 0x100 && size <= 0x10000U &&
		    base >= 0x100000;
	return 0;
}

static enum usb2_result
wait_reg(const struct usb2_bus *b, unsigned off, unsigned width,
	uint32_t mask, uint32_t want, unsigned milliseconds)
{
	uint32_t v;
	unsigned i;
	for (i = 0; i <= milliseconds; i++) {
		if (b->read(b->ctx, off, width, &v) ||
		    v == (width == 2 ? 0xffffU : UINT32_MAX))
			return USB2_IO;
		if ((v & mask) == want)
			return USB2_OK;
		if (i != milliseconds && b->delay_ms(b->ctx))
			return USB2_IO;
	}
	return USB2_TIMEOUT;
}

enum usb2_result
usb2_inspect(const struct usb2_bus *b, enum usb2_kind kind, uint32_t size,
	struct usb2_info *info)
{
	uint32_t v, hcs;
	unsigned i, off, width;
	struct usb2_info found = {0};

	if (kind == USB2_EHCI) {
		if (size < 0x100)
			return USB2_INVALID;
		if (b->read(b->ctx, 0, 4, &v) || v == UINT32_MAX)
			return USB2_IO;
		found.opbase = v & 0xffU;
		/* The supported controllers expose EHCI 1.0; CAPLENGTH is a
		 * byte offset, unlike its operational register BAR. */
		if ((v >> 16) != 0x100U || found.opbase < 0x10 ||
		    (found.opbase & 3))
			return USB2_INVALID;
		if (b->read(b->ctx, EHCI_CAP_HCS, 4, &hcs) ||
		    b->read(b->ctx, EHCI_CAP_HCC, 4, &v) ||
		    hcs == UINT32_MAX || v == UINT32_MAX)
			return USB2_IO;
		found.ports = hcs & 0xfU;
		found.power_control = !!(hcs & 0x10U);
		found.companions = (hcs >> 12) & 0xfU;
		found.eecp = (v >> 8) & 0xffU;
		if (!found.ports || found.opbase + EHCI_PORTSC +
		    4U * found.ports > size)
			return USB2_INVALID;
		width = 4;
		off = found.opbase + EHCI_PORTSC;
		if (b->read(b->ctx, found.opbase + EHCI_STS, 4, &v) ||
		    v == UINT32_MAX)
			return USB2_IO;
		found.halted = !!(v & EHCI_STS_HALTED);
	} else if (kind == USB2_UHCI) {
		if (size < 0x20)
			return USB2_INVALID;
		/* ICH7, ICH9 and PIIX UHCI companion functions have two ports. */
		found.ports = 2;
		width = 2;
		off = UHCI_PORTSC;
		if (b->read(b->ctx, UHCI_STS, 2, &v) || v == 0xffffU)
			return USB2_IO;
		found.halted = !!(v & UHCI_STS_HALTED);
	} else
		return USB2_INVALID;

	for (i = 0; i < found.ports; i++) {
		if (b->read(b->ctx, off + i * width, width, &v) ||
		    v == (width == 2 ? 0xffffU : UINT32_MAX))
			return USB2_IO;
		if (kind == USB2_UHCI && !(v & UHCI_PORT_VALID))
			return USB2_INVALID;
		if (v & PORT_CONNECTED)
			found.connected |= 1U << i;
		if (v & PORT_ENABLED)
			found.enabled |= 1U << i;
		if (kind == USB2_EHCI && (v & EHCI_PORT_OWNER))
			found.companion |= 1U << i;
	}
	*info = found;
	return USB2_OK;
}

/* Traverse the EHCI extended PCI capability chain without MMIO writes.
 * A bad pointer, cycle or BIOS that refuses ownership must prevent reset. */
static enum usb2_result
ehci_handoff(const struct usb2_bus *b, unsigned ptr)
{
	uint64_t seen = 0;
	uint32_t v;
	unsigned i;
	int requested;
	while (ptr) {
		if (ptr < 0x40 || ptr > 0xfc || (ptr & 3) ||
		    (seen & (UINT64_C(1) << (ptr / 4))))
			return USB2_INVALID;
		seen |= UINT64_C(1) << (ptr / 4);
		if (b->cfg_read(b->ctx, ptr, 4, &v) || v == UINT32_MAX)
			return USB2_IO;
		if ((v & 0xffU) != EHCI_LEGACY_CAP_ID) {
			ptr = (v >> 8) & 0xffU;
			continue;
		}
		if (ptr > 0xf8)
			return USB2_INVALID;
		requested = !(v & EHCI_OS_OWNED);
		/* The semaphore is its own byte; never write reserved bits
		 * or the adjacent BIOS-owned byte by rewriting a dword. */
		if (requested && b->cfg_write(b->ctx, ptr + 3, 1, 1))
			return USB2_IO;
		for (i = 0; i <= HANDOFF_MS; i++) {
			if (b->cfg_read(b->ctx, ptr, 4, &v) || v == UINT32_MAX)
				break;
			if ((v & (EHCI_BIOS_OWNED | EHCI_OS_OWNED)) ==
			    EHCI_OS_OWNED) {
				/* Disable SMI enables, not W1C status bits. */
				if (b->cfg_write(b->ctx, ptr + 4, 4, 0) ||
				    b->cfg_read(b->ctx, ptr + 4, 4, &v) ||
				    v == UINT32_MAX || (v & EHCI_SMI_ENABLES))
					return USB2_IO;
				return USB2_OK;
			}
			if (i != HANDOFF_MS && b->delay_ms(b->ctx))
				break;
		}
		if (requested)
			(void)b->cfg_write(b->ctx, ptr + 3, 1, 0);
		return USB2_FIRMWARE;
	}
	return USB2_OK;	/* No legacy support capability on this controller. */
}

static enum usb2_result
disable_master(const struct usb2_bus *b)
{
	uint32_t v;
	if (b->cfg_read(b->ctx, PCI_CMD, 2, &v) || v == 0xffffU)
		return USB2_IO;
	if ((v & PCI_CMD_MASTER) &&
	    b->cfg_write(b->ctx, PCI_CMD, 2, v & ~PCI_CMD_MASTER))
		return USB2_IO;
	if (b->cfg_read(b->ctx, PCI_CMD, 2, &v) ||
	    v == 0xffffU || (v & PCI_CMD_MASTER))
		return USB2_IO;
	return USB2_OK;
}

enum usb2_result
usb2_reset(const struct usb2_bus *b, enum usb2_kind kind, uint32_t size,
	struct usb2_info *info)
{
	enum usb2_result r, master;
	struct usb2_info before;
	uint32_t v, halted, run, reset, active_reset, ack;
	unsigned cmd, sts, intr, width;

	r = usb2_inspect(b, kind, size, &before);
	if (r != USB2_OK)
		return r;

	if (kind == USB2_EHCI) {
		r = ehci_handoff(b, before.eecp);
		if (r != USB2_OK)
			return r;
		cmd = before.opbase + EHCI_CMD;
		sts = before.opbase + EHCI_STS;
		intr = before.opbase + EHCI_INTR;
		width = 4;
		run = EHCI_CMD_RS | EHCI_CMD_PSE | EHCI_CMD_ASE;
		halted = EHCI_STS_HALTED;
		reset = EHCI_CMD_RESET;
		active_reset = reset;
		ack = EHCI_STS_W1C;
	} else {
		/* Explicit takeover on known Intel legacy controllers only.
		 * Leave status bits untouched and disable legacy SMI/routing. */
		if (b->cfg_read(b->ctx, UHCI_LEGSUP, 2, &v) || v == 0xffffU ||
		    b->cfg_write(b->ctx, UHCI_LEGSUP, 2, 0) ||
		    b->cfg_read(b->ctx, UHCI_LEGSUP, 2, &v) ||
		    v == 0xffffU || (v & UHCI_LEGACY_ENABLES))
			return USB2_FIRMWARE;
		cmd = UHCI_CMD;
		sts = UHCI_STS;
		intr = UHCI_INTR;
		width = 2;
		run = UHCI_CMD_RS;
		halted = UHCI_STS_HALTED;
		reset = UHCI_CMD_RESET;
		active_reset = reset | 4U; /* UHCI global reset */
		ack = UHCI_STS_W1C;
	}

	/* Do not allocate DMA queues or register IRQs in this first stage.
	 * After handoff, even on a halt timeout, disable bus mastering to
	 * prevent execution of an abandoned firmware schedule. */
	r = wait_reg(b, cmd, width, active_reset, 0, RESET_MS);
	if (r != USB2_OK) {
		(void)disable_master(b);
		return r;
	}
	r = USB2_IO;
	if (!b->write(b->ctx, intr, width, 0) &&
	    !b->read(b->ctx, cmd, width, &v) &&
	    v != (width == 2 ? 0xffffU : UINT32_MAX) &&
	    !b->write(b->ctx, cmd, width, v & ~run))
		r = wait_reg(b, sts, width, halted, halted, HALT_MS);
	master = disable_master(b);
	if (r != USB2_OK)
		return r;
	if (master != USB2_OK)
		return master;

	if (b->write(b->ctx, cmd, width, reset))
		return USB2_IO;
	r = wait_reg(b, cmd, width, active_reset | run, 0, RESET_MS);
	if (r != USB2_OK)
		return r;
	r = wait_reg(b, sts, width, halted, halted, HALT_MS);
	if (r != USB2_OK)
		return r;
	if (b->write(b->ctx, intr, width, 0) ||
	    b->write(b->ctx, sts, width, ack) ||
	    b->read(b->ctx, intr, width, &v) || v)
		return USB2_IO;
	if (disable_master(b) != USB2_OK)
		return USB2_IO;
	r = usb2_inspect(b, kind, size, info);
	if (r == USB2_OK && !info->halted)
		return USB2_IO;
	return r;
}
