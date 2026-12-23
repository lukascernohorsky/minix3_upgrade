/*
 * EHCI endpoint-zero schedule construction for native i386 USB2.
 * Independently implemented from EHCI 1.0 queue diagrams and the
 * register/descriptor definitions described in usb2.c (NetBSD reference).
 * No hardware activation: VM cannot yet hold DMA pages across owner death.
 */
#include "usb2.h"
#include <string.h>

#define TERM 1U
#define QH_TYPE 2U
#define QH_H (1U << 15)
#define QH_DTC (1U << 14)
#define QH_HIGH (2U << 12)
#define QH_MPS64 (64U << 16)
#define QH_MULT1 (1U << 30)
#define QTD_ACTIVE 0x80U
#define QTD_ERRORS 0x7cU
#define QTD_CERR3 (3U << 10)
#define QTD_IOC (1U << 15)
#define QTD_DT1 (1U << 31)
#define QTD_IN (1U << 8)
#define QTD_SETUP (2U << 8)
#define QTD_OUT 0U
#define QTD_REMAIN 0x7fff0000U

#define PCI_CMD 4U
#define PCI_MASTER 4U
#define HC_CMD_ACTIVE 0xb3U
#define HC_STS_HALTED 0x1000U
#define HC_STS_SCHEDULES 0xc000U
#define PORT_CONNECT 1U
#define PORT_ENABLE 4U
#define PORT_UNSAFE (0x10U | 0x40U | 0x80U | 0x100U | 0x2000U | 0xf0000U)

static void
qtd(struct usb2_ehci_page *p, unsigned off, uint32_t next,
    uint32_t alternate, uint32_t token, uint32_t buffer)
{
	uint32_t *d = &p->word[off / 4];
	d[0] = next;
	d[1] = alternate;
	d[2] = token | QTD_ACTIVE | QTD_CERR3;
	d[3] = buffer;
	/* All five extended pointers and unused buffer pages are zero. */
}

static int
valid_request(uint32_t physical, enum usb2_ehci_request request,
    unsigned device, unsigned address)
{
	return physical && !(physical & (USB2_EHCI_PAGE_SIZE - 1)) &&
	    physical <= UINT32_MAX - (USB2_EHCI_PAGE_SIZE - 1) &&
	    device <= 127 &&
	    (request == USB2_GET_DESCRIPTOR ? address == 0 :
	    (request == USB2_SET_ADDRESS && device == 0 && address &&
	    address <= 127));
}

static void
encode_setup(uint8_t *setup, enum usb2_ehci_request request, unsigned address)
{
	memset(setup, 0, 8);
	if (request == USB2_GET_DESCRIPTOR) {
		setup[0] = 0x80; /* standard device-to-host device request */
		setup[1] = 6;    /* GET_DESCRIPTOR */
		setup[3] = 1;    /* wValue = device descriptor type, index zero */
		setup[6] = USB2_DEVICE_DESCRIPTOR_SIZE; /* exact device length */
	} else {
		setup[1] = 5; /* SET_ADDRESS, standard host-to-device */
		setup[2] = (uint8_t)address;
	}
}

enum usb2_result
usb2_ehci_build(struct usb2_ehci_page *p, uint32_t physical,
    enum usb2_ehci_request request, unsigned device, unsigned address)
{
	uint8_t *setup;
	uint32_t setup_next, status_pid;
	if (!p || !valid_request(physical, request, device, address))
		return USB2_INVALID;
	memset(p, 0, sizeof(*p));
	/* Self-linked async QH. Endpoint zero, high speed max packet 64,
	 * data-toggle control in the qTD, one transaction per microframe.
	 * Hardware overlay starts with no current qTD. */
	p->word[0] = physical | QH_TYPE;
	p->word[1] = device | QH_HIGH | QH_DTC | QH_H | QH_MPS64;
	p->word[2] = QH_MULT1;
	p->word[4] = physical + USB2_EHCI_SETUP_QTD;
	p->word[5] = TERM;
	setup = (uint8_t *)p + USB2_EHCI_SETUP_BUF;
	encode_setup(setup, request, address);
	if (request == USB2_GET_DESCRIPTOR) {
		setup_next = physical + USB2_EHCI_DATA_QTD;
		status_pid = QTD_OUT;
		/* Alternate path after a short IN must still complete status. */
		qtd(p, USB2_EHCI_DATA_QTD, physical + USB2_EHCI_STATUS_QTD,
		    physical + USB2_EHCI_STATUS_QTD, QTD_DT1 | QTD_IN |
		    (USB2_DEVICE_DESCRIPTOR_SIZE << 16), physical + USB2_EHCI_DATA_BUF);
	} else {
		setup_next = physical + USB2_EHCI_STATUS_QTD;
		status_pid = QTD_IN;
	}
	qtd(p, USB2_EHCI_SETUP_QTD, setup_next, TERM,
	    QTD_SETUP | (8U << 16), physical + USB2_EHCI_SETUP_BUF);
	qtd(p, USB2_EHCI_STATUS_QTD, TERM, TERM,
	    QTD_DT1 | QTD_IOC | status_pid, 0);
	return USB2_OK;
}

enum usb2_result
usb2_ehci_complete(const volatile struct usb2_ehci_page *p,
    uint32_t physical, enum usb2_ehci_request request, unsigned device,
    unsigned address)
{
	const volatile uint8_t *data, *setup_bytes;
	uint8_t expected[8];
	uint32_t setup, status, input = 0, setup_next, status_pid;
	unsigned i;
	if (!p || !valid_request(physical, request, device, address))
		return USB2_INVALID;
	/* A zero or mismatched page is not a successful SET_ADDRESS.
	 * Validate static link/QH/request fields against the exact submitted
	 * physical page and operation before interpreting writeback tokens.
	 * Do not compare controller-owned current/overlay/toggle/buffers. */
	if (p->word[0] != (physical | QH_TYPE) ||
	    p->word[1] != (device | QH_HIGH | QH_DTC | QH_H | QH_MPS64) ||
	    p->word[2] != QH_MULT1 ||
	    p->word[USB2_EHCI_SETUP_QTD / 4 + 1] != TERM ||
	    p->word[USB2_EHCI_STATUS_QTD / 4] != TERM ||
	    p->word[USB2_EHCI_STATUS_QTD / 4 + 1] != TERM)
		return USB2_TRANSFER;
	encode_setup(expected, request, address);
	setup_bytes = (const volatile uint8_t *)p + USB2_EHCI_SETUP_BUF;
	for (i = 0; i < sizeof(expected); i++)
		if (setup_bytes[i] != expected[i])
			return USB2_TRANSFER;
	setup = p->word[(USB2_EHCI_SETUP_QTD + USB2_EHCI_TOKEN) / 4];
	status = p->word[(USB2_EHCI_STATUS_QTD + USB2_EHCI_TOKEN) / 4];
	if (request == USB2_GET_DESCRIPTOR) {
		setup_next = physical + USB2_EHCI_DATA_QTD;
		status_pid = QTD_OUT;
		input = p->word[(USB2_EHCI_DATA_QTD + USB2_EHCI_TOKEN) / 4];
		if (p->word[USB2_EHCI_DATA_QTD / 4] != physical + USB2_EHCI_STATUS_QTD ||
		    p->word[USB2_EHCI_DATA_QTD / 4 + 1] != physical + USB2_EHCI_STATUS_QTD ||
		    (input & (3U << 8)) != QTD_IN)
			return USB2_TRANSFER;
	} else {
		setup_next = physical + USB2_EHCI_STATUS_QTD;
		status_pid = QTD_IN;
	}
	if (p->word[USB2_EHCI_SETUP_QTD / 4] != setup_next ||
	    (setup & (3U << 8)) != QTD_SETUP ||
	    (status & ((3U << 8) | QTD_IOC)) != (status_pid | QTD_IOC))
		return USB2_TRANSFER;
	if ((setup | status | input) & QTD_ERRORS)
		return USB2_TRANSFER;
	if ((setup | status | input) & QTD_ACTIVE)
		return USB2_PENDING;
	if ((setup | status | input) & QTD_REMAIN)
		return USB2_TRANSFER;
	if (request == USB2_GET_DESCRIPTOR) {
		struct usb2_device_descriptor desc;
		data = (const volatile uint8_t *)p + USB2_EHCI_DATA_BUF;
		return usb2_decode_device(data, USB2_DEVICE_DESCRIPTOR_SIZE,
		    USB2_SPEED_HIGH, &desc);
	}
	return USB2_OK;
}

static int
read32(const struct usb2_bus *b, unsigned off, uint32_t *v)
{
	return !b->read(b->ctx, off, 4, v) && *v != UINT32_MAX;
}

enum usb2_result
usb2_ehci_prepare(const struct usb2_bus *b, uint32_t size,
    unsigned selected, struct usb2_ehci_page *p, uint32_t physical)
{
	struct usb2_info hc;
	uint32_t cmd, status, intr, pci, v;
	unsigned port;
	enum usb2_result rc;
	if (!selected || !p)
		return USB2_INVALID;
	rc = usb2_inspect(b, USB2_EHCI, size, &hc);
	if (rc != USB2_OK)
		return rc;
	if (selected > hc.ports)
		return USB2_INVALID;
	if (b->cfg_read(b->ctx, PCI_CMD, 2, &pci) || pci == 0xffffU ||
	    !read32(b, hc.opbase, &cmd) || !read32(b, hc.opbase + 4, &status) ||
	    !read32(b, hc.opbase + 8, &intr))
		return USB2_IO;
	if ((pci & PCI_MASTER) || (cmd & HC_CMD_ACTIVE) || intr ||
	    !(status & HC_STS_HALTED) || (status & HC_STS_SCHEDULES))
		return USB2_PORT_BUSY;
	/* Address zero must not be shared by multiple enabled EHCI devices.
	 * Gate is read-only and never installs a physical pointer in the HC. */
	for (port = 1; port <= hc.ports; port++) {
		if (!read32(b, hc.opbase + 0x44 + 4*(port-1), &v))
			return USB2_IO;
		if (port == selected) {
			if ((v & PORT_UNSAFE) ||
			    (v & (PORT_CONNECT | PORT_ENABLE)) != (PORT_CONNECT | PORT_ENABLE) ||
			    (hc.power_control && !(v & 0x1000U)))
				return USB2_PORT_BUSY;
		} else if ((v & PORT_ENABLE) && !(v & 0x2000U))
			return USB2_PORT_BUSY;
	}
	return usb2_ehci_build(p, physical, USB2_GET_DESCRIPTOR, 0, 0);
}
