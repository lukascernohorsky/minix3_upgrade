/*
 * Root-port bring-up on an already quiesced, DMA-disabled EHCI/UHCI.
 * Register definitions and reset sequencing reference NetBSD 11
 * sys/dev/usb/{ehci,uhci}{.c,reg.h} at
 * 654655e59c0a07a220db08a3e12954e2dd33b064.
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
#include <string.h>

#define PCI_CMD 0x04
#define PCI_CMD_MASTER 0x04U

#define EHCI_CMD_ACTIVE 0xb3U	/* run, HC/reset, light reset, schedules */
#define EHCI_STS 0x04
#define EHCI_STS_HALTED 0x1000U
#define EHCI_STS_SCHEDULES 0xc000U
#define EHCI_INTR 0x08
#define EHCI_CONFIGFLAG 0x40
#define EHCI_CF 1U
#define EHCI_PORTSC 0x44
#define EHCI_PORT_OWNER 0x2000U
#define EHCI_PORT_POWER 0x1000U
#define EHCI_PORT_LS 0xc00U
#define EHCI_PORT_LOW 0x400U
#define EHCI_PORT_RESET 0x100U
#define EHCI_PORT_BUSY (0xf0000U | 0x80U | 0x40U)
#define EHCI_PORT_OC 0x10U
/* Only intentional RW control bits. Do not copy CSC/PEC/OCC (W1C),
 * reserved, line state, test mode or resume/suspend bits from a read. */
#define EHCI_PORT_KEEP (0x700000U | 0xc000U | EHCI_PORT_OWNER | EHCI_PORT_POWER)

#define UHCI_CMD_ACTIVE 0x1fU	/* run, host/global reset, suspend/resume */
#define UHCI_STS 0x02
#define UHCI_STS_HALTED 0x20U
#define UHCI_INTR 0x04
#define UHCI_PORTSC 0x10
#define UHCI_PORT_VALID 0x80U
#define UHCI_PORT_RESET 0x200U
#define UHCI_PORT_LOW 0x100U
#define UHCI_PORT_BUSY (0x1000U | 0x40U)
#define UHCI_PORT_OC 0x400U
#define PORT_CONNECTED 1U
#define PORT_ENABLED 4U
#define DEBOUNCE_MS 100U
#define PORT_RESET_MS 50U
#define RECOVERY_MS 10U
#define RESET_CLEAR_MS 100U
#define ENABLE_MS 100U

struct port_ctx {
	const struct usb2_bus *bus;
	enum usb2_kind kind;
	struct usb2_info hc;
	unsigned width, off;
	uint32_t reset, busy, oc;
	uint32_t cfgflag;
	int routed, power_changed, touched;
};

static enum usb2_result
read_reg(const struct port_ctx *p, unsigned off, uint32_t *value)
{
	if (p->bus->read(p->bus->ctx, off, p->width, value) ||
	    *value == (p->width == 2 ? 0xffffU : UINT32_MAX))
		return USB2_IO;
	return USB2_OK;
}

static enum usb2_result
read_port(const struct port_ctx *p, uint32_t *value)
{
	enum usb2_result rc = read_reg(p, p->off, value);
	if (rc == USB2_OK && p->kind == USB2_UHCI &&
	    !(*value & UHCI_PORT_VALID))
		return USB2_INVALID;
	return rc;
}

static enum usb2_result
write_port(const struct port_ctx *p, uint32_t before, uint32_t bits)
{
	/* UHCI has no power/owner/indicator writable bits. All status
	 * change indications must be written zero in both protocols. */
	uint32_t value = bits;
	if (p->kind == USB2_EHCI)
		value |= before & EHCI_PORT_KEEP;
	return p->bus->write(p->bus->ctx, p->off, p->width, value) ?
	    USB2_IO : USB2_OK;
}

/* Re-check the firmware handshake made by stage 1; a quiescent
 * host alone does not prove that the BIOS released ownership. */
static enum usb2_result
check_firmware(const struct port_ctx *p)
{
	unsigned where = p->hc.eecp;
	uint64_t seen = 0;
	uint32_t v;
	if (p->kind == USB2_UHCI) {
		if (p->bus->cfg_read(p->bus->ctx, 0xc0, 2, &v) || v == 0xffffU)
			return USB2_IO;
		return (v & 0x20b0U) ? USB2_FIRMWARE : USB2_OK;
	}
	while (where) {
		if (where < 0x40 || where > 0xfc || (where & 3) ||
		    (seen & (UINT64_C(1) << (where / 4))))
			return USB2_INVALID;
		seen |= UINT64_C(1) << (where / 4);
		if (p->bus->cfg_read(p->bus->ctx, where, 4, &v) || v == UINT32_MAX)
			return USB2_IO;
		if ((v & 0xffU) != 1) {
			where = (v >> 8) & 0xffU;
			continue;
		}
		if (where > 0xf8)
			return USB2_INVALID;
		if ((v & 0x01010000U) != 0x01000000U)
			return USB2_FIRMWARE;
		if (p->bus->cfg_read(p->bus->ctx, where + 4, 4, &v) || v == UINT32_MAX)
			return USB2_IO;
		return (v & 0xe011U) ? USB2_FIRMWARE : USB2_OK;
	}
	return USB2_OK;
}

static enum usb2_result
check_safe(const struct port_ctx *p)
{
	uint32_t v;
	unsigned base = p->hc.opbase;
	if (p->bus->cfg_read(p->bus->ctx, PCI_CMD, 2, &v) || v == 0xffffU)
		return USB2_IO;
	if (v & PCI_CMD_MASTER)
		return USB2_PORT_BUSY;
	if (read_reg(p, base, &v) != USB2_OK)
		return USB2_IO;
	if (v & (p->kind == USB2_EHCI ? EHCI_CMD_ACTIVE : UHCI_CMD_ACTIVE))
		return USB2_PORT_BUSY;
	if (read_reg(p, base + (p->kind == USB2_EHCI ? EHCI_STS : UHCI_STS),
	    &v) != USB2_OK)
		return USB2_IO;
	if (p->kind == USB2_EHCI ?
	    (!(v & EHCI_STS_HALTED) || (v & EHCI_STS_SCHEDULES)) :
	    !(v & UHCI_STS_HALTED))
		return USB2_PORT_BUSY;
	if (read_reg(p, base + (p->kind == USB2_EHCI ? EHCI_INTR : UHCI_INTR),
	    &v) != USB2_OK)
		return USB2_IO;
	return v ? USB2_PORT_BUSY : check_firmware(p);
}

static enum usb2_result
sleep_ms(const struct port_ctx *p, unsigned ms)
{
	unsigned i;
	for (i = 0; i < ms; i++)
		if (p->bus->delay_ms(p->bus->ctx))
			return USB2_IO;
	return USB2_OK;
}

static enum usb2_result
check_port(const struct port_ctx *p, uint32_t *v)
{
	enum usb2_result rc = read_port(p, v);
	if (rc != USB2_OK)
		return rc;
	if (*v & p->oc)
		return USB2_OVERCURRENT;
	if (*v & p->busy)
		return USB2_PORT_BUSY;
	if (!(*v & PORT_CONNECTED) ||
	    (p->kind == USB2_EHCI && p->hc.power_control &&
	    !(*v & EHCI_PORT_POWER)))
		return USB2_NO_DEVICE;
	if (p->kind == USB2_EHCI && (*v & EHCI_PORT_OWNER))
		return USB2_COMPANION;
	return USB2_OK;
}

static enum usb2_result
connected_for(const struct port_ctx *p, unsigned ms, uint32_t must_set,
    uint32_t must_clear, uint32_t *v)
{
	unsigned i;
	enum usb2_result rc;
	for (i = 0; i <= ms; i++) {
		rc = check_port(p, v);
		if (rc != USB2_OK)
			return rc;
		if ((*v & must_set) != must_set || (*v & must_clear))
			return USB2_IO;
		if (i != ms && p->bus->delay_ms(p->bus->ctx))
			return USB2_IO;
	}
	return USB2_OK;
}

static enum usb2_result
wait_port(const struct port_ctx *p, uint32_t mask, uint32_t expected,
    unsigned ms, uint32_t *v)
{
	unsigned i;
	enum usb2_result rc;
	for (i = 0; i <= ms; i++) {
		rc = check_port(p, v);
		if (rc != USB2_OK)
			return rc;
		if ((*v & mask) == expected)
			return USB2_OK;
		if (i != ms && p->bus->delay_ms(p->bus->ctx))
			return USB2_IO;
	}
	return USB2_TIMEOUT;
}

static enum usb2_result
handoff_companion(struct port_ctx *p, uint32_t v)
{
	enum usb2_result rc;
	unsigned i;
	if (!p->hc.companions)
		return USB2_UNSUPPORTED;
	p->touched = 1;
	rc = write_port(p, v, EHCI_PORT_OWNER);
	if (rc != USB2_OK)
		return rc;
	for (i = 0; i <= ENABLE_MS; i++) {
		rc = read_port(p, &v);
		if (rc != USB2_OK)
			return rc;
		if (v & p->oc)
			return USB2_OVERCURRENT;
		/* CCS can disappear from the EHCI view upon ownership change. */
		if (v & EHCI_PORT_OWNER)
			return USB2_COMPANION;
		if (i != ENABLE_MS && p->bus->delay_ms(p->bus->ctx))
			return USB2_IO;
	}
	return USB2_TIMEOUT;
}

/* On failure return to the quiesced controller state. Never write W1C
 * bits. Deassert reset even if a delay or subsequent read failed where
 * possible; report failed cleanup rather than concealing a stuck port. */
static enum usb2_result
cleanup_port(struct port_ctx *p)
{
	enum usb2_result rc = USB2_OK;
	uint32_t v;
	if (p->touched) {
		if (read_port(p, &v) != USB2_OK)
			rc = USB2_IO;
		else {
			if (p->power_changed)
				v &= ~EHCI_PORT_POWER;
			if (write_port(p, v, 0) != USB2_OK ||
			    read_port(p, &v) != USB2_OK ||
			    (v & p->reset) ||
			    (p->power_changed && (v & EHCI_PORT_POWER)))
				rc = USB2_IO;
		}
	}
	if (p->routed &&
	    (p->bus->write(p->bus->ctx, p->hc.opbase + EHCI_CONFIGFLAG,
	    p->width, p->cfgflag & EHCI_CF) ||
	    read_reg(p, p->hc.opbase + EHCI_CONFIGFLAG, &v) != USB2_OK ||
	    (v & EHCI_CF) != (p->cfgflag & EHCI_CF)))
		rc = USB2_IO;
	return rc;
}

enum usb2_result
usb2_port_reset(const struct usb2_bus *b, enum usb2_kind kind,
	uint32_t size, unsigned port, struct usb2_port_info *out)
{
	struct port_ctx p = {0};
	struct usb2_port_info result = {0};
	uint32_t v = 0;
	enum usb2_result rc;

	result.port = port;
	*out = result;
	p.bus = b;
	p.kind = kind;
	rc = usb2_inspect(b, kind, size, &p.hc);
	if (rc != USB2_OK)
		return rc;
	if (!port || port > p.hc.ports)
		return USB2_INVALID;
	if (kind == USB2_EHCI) {
		p.width = 4;
		p.off = p.hc.opbase + EHCI_PORTSC + 4 * (port - 1);
		p.reset = EHCI_PORT_RESET;
		p.busy = EHCI_PORT_BUSY;
		p.oc = EHCI_PORT_OC;
	} else {
		p.width = 2;
		p.off = UHCI_PORTSC + 2 * (port - 1);
		p.reset = UHCI_PORT_RESET;
		p.busy = UHCI_PORT_BUSY;
		p.oc = UHCI_PORT_OC;
	}
	rc = check_safe(&p);
	if (rc != USB2_OK)
		return rc;

	/* Caller has already reset and quiesced the entire permitted PCI
	 * topology. CF routes EHCI root ports to EHCI; it is deliberately
	 * not changed by inspection or by the first-stage reset alone. */
	if (kind == USB2_EHCI) {
		rc = read_reg(&p, p.hc.opbase + EHCI_CONFIGFLAG, &p.cfgflag);
		if (rc != USB2_OK)
			return rc;
		if (!(p.cfgflag & EHCI_CF)) {
			p.routed = 1;
			if (b->write(b->ctx, p.hc.opbase + EHCI_CONFIGFLAG, 4,
			    EHCI_CF) || read_reg(&p, p.hc.opbase + EHCI_CONFIGFLAG,
			    &v) != USB2_OK || !(v & EHCI_CF)) {
				rc = USB2_IO;
				goto fail;
			}
			rc = sleep_ms(&p, 20);
			if (rc != USB2_OK)
				goto fail;
		}
	}
	rc = read_port(&p, &v);
	if (rc != USB2_OK)
		goto fail;
	if (v & p.oc) {
		rc = USB2_OVERCURRENT;
		goto fail;
	}
	if (v & (p.busy | p.reset)) {
		rc = USB2_PORT_BUSY;
		goto fail;
	}
	if (kind == USB2_EHCI && p.hc.power_control && !(v & EHCI_PORT_POWER)) {
		p.power_changed = p.touched = 1;
		rc = write_port(&p, v, EHCI_PORT_POWER);
		if (rc != USB2_OK)
			goto fail;
		rc = sleep_ms(&p, DEBOUNCE_MS);
		if (rc != USB2_OK)
			goto fail;
		rc = read_port(&p, &v);
		if (rc != USB2_OK || !(v & EHCI_PORT_POWER)) {
			rc = USB2_IO;
			goto fail;
		}
	}

	rc = connected_for(&p, DEBOUNCE_MS, 0, p.reset, &v);
	if (rc != USB2_OK)
		goto fail;
	if (kind == USB2_EHCI && (v & EHCI_PORT_LS) == EHCI_PORT_LOW)
		goto companion;

	/* Assert reset for >=50ms; sample connection/overcurrent at 1ms
	 * intervals. USB devices return to default address zero as a
	 * result of a successful port reset, not a SET_ADDRESS transfer. */
	p.touched = 1;
	rc = write_port(&p, v, p.reset);
	if (rc != USB2_OK)
		goto fail;
	rc = wait_port(&p, p.reset, p.reset, RESET_CLEAR_MS, &v);
	if (rc != USB2_OK)
		goto fail;
	rc = connected_for(&p, PORT_RESET_MS, p.reset, PORT_ENABLED, &v);
	if (rc != USB2_OK)
		goto fail;
	if (!(v & p.reset)) {
		rc = USB2_IO;	/* early deassertion cannot qualify reset */
		goto fail;
	}
	rc = write_port(&p, v, 0);
	if (rc != USB2_OK)
		goto fail;
	rc = wait_port(&p, p.reset, 0, RESET_CLEAR_MS, &v);
	if (rc != USB2_OK)
		goto fail;
	rc = connected_for(&p, RECOVERY_MS, 0, p.reset, &v);
	if (rc != USB2_OK)
		goto fail;
	if (kind == USB2_EHCI) {
		if (!(v & PORT_ENABLED))
			goto companion;
		result.speed = USB2_SPEED_HIGH;
	} else {
		rc = write_port(&p, v, PORT_ENABLED);
		if (rc != USB2_OK)
			goto fail;
		rc = wait_port(&p, PORT_ENABLED, PORT_ENABLED, ENABLE_MS, &v);
		if (rc != USB2_OK)
			goto fail;
		rc = connected_for(&p, RECOVERY_MS, PORT_ENABLED, p.reset, &v);
		if (rc != USB2_OK)
			goto fail;
		if (!(v & PORT_ENABLED)) {
			rc = USB2_IO;
			goto fail;
		}
		result.speed = (v & UHCI_PORT_LOW) ?
		    USB2_SPEED_LOW : USB2_SPEED_FULL;
	}
	rc = check_safe(&p);
	if (rc != USB2_OK)
		goto fail;
	rc = check_port(&p, &v);
	if (rc != USB2_OK)
		goto fail;
	if ((v & p.reset) || !(v & PORT_ENABLED)) {
		rc = USB2_IO;
		goto fail;
	}
	result.status = v;
	*out = result;
	return USB2_OK;

companion:
	rc = handoff_companion(&p, v);
	if (rc == USB2_COMPANION) {
		enum usb2_result readrc = read_port(&p, &v);
		if (readrc != USB2_OK) {
			rc = readrc;
			goto fail;
		}
		rc = check_safe(&p);
		if (rc != USB2_OK)
			goto fail;
		rc = read_port(&p, &v);
		if (rc != USB2_OK)
			goto fail;
		if (!(v & EHCI_PORT_OWNER) || (v & p.reset) || (v & p.oc)) {
			rc = USB2_IO;
			goto fail;
		}
		result.status = v;
		*out = result;
		/* Successful routing is not an EHCI high-speed reset. Leave
		 * owner routing in place for a future companion data plane. */
		return USB2_COMPANION;
	}
fail:
	result.status = v;
	*out = result;
	if (cleanup_port(&p) != USB2_OK)
		return USB2_IO;
	return rc;
}


/* Strict unsigned decimal/hex arguments: no signs, whitespace or wrap. */
static int
parse_number(const char *arg, unsigned base, unsigned max, unsigned *out)
{
	unsigned n = 0, digit;
	if (!*arg)
		return 0;
	for (; *arg; arg++) {
		if (*arg >= '0' && *arg <= '9')
			digit = (unsigned)(*arg - '0');
		else if (*arg >= 'a' && *arg <= 'f')
			digit = (unsigned)(*arg - 'a') + 10;
		else if (*arg >= 'A' && *arg <= 'F')
			digit = (unsigned)(*arg - 'A') + 10;
		else
			return 0;
		if (digit >= base || digit > max || n > (max - digit) / base)
			return 0;
		n = n * base + digit;
	}
	if (!n)
		return 0;
	*out = n;
	return 1;
}

int
usb2_parse_options(int argc, char *const *argv, struct usb2_options *out)
{
	struct usb2_options o = {0};
	int i, reset_seen = 0;
	for (i = 1; i < argc; i++) {
		if (!reset_seen && (strcmp(argv[i], "reset=1") == 0 ||
		    strcmp(argv[i], "reset=0") == 0)) {
			o.reset = argv[i][6] == '1';
			reset_seen = 1;
		} else if (!o.prepare_descriptor && strcmp(argv[i], "prepare=descriptor") == 0) {
			o.prepare_descriptor = 1;
		} else if (!o.require_both && strcmp(argv[i], "require=both") == 0) {
			o.require_both = 1;
		} else if (!o.product && strncmp(argv[i], "controller=", 11) == 0 &&
		    strlen(argv[i]+11) == 4 &&
		    parse_number(argv[i]+11, 16, 0xffff, &o.product)) {
			/* Explicit controller product. */
		} else if (!o.port && strncmp(argv[i], "port=", 5) == 0 &&
		    strlen(argv[i]+5) <= 2 &&
		    parse_number(argv[i]+5, 10, 15, &o.port)) {
			/* Explicit one-based root hub port. */
		} else
			return 0;
	}
	if ((o.port || o.product) &&
	    (!o.port || !o.product || !o.reset || !o.require_both))
		return 0;
	if (o.prepare_descriptor && !o.port)
		return 0;
	*out = o;
	return 1;
}
