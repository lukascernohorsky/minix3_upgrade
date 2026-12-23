/* Native MINIX i386 EHCI/UHCI attachment service. Not a USB bus service yet. */
#include <minix/drivers.h>
#include <minix/vm.h>
#include <machine/pci.h>
#include <sys/mman.h>
#include <stdio.h>
#include "usb2.h"

struct regs {
	int devind;
	int io;
	uint32_t base, size;
	volatile uint8_t *mmio;
};

static struct usb2_options options;
static int reserved[32];
static unsigned nr_reserved;

static int
valid_access(const struct regs *r, unsigned off, unsigned width)
{
	return (width == (r->io ? 2U : 4U)) &&
	    !(off & (width - 1)) && width <= r->size &&
	    off <= r->size - width;
}

static int
reg_read(void *ctx, unsigned off, unsigned width, uint32_t *value)
{
	struct regs *r = ctx;
	if (!valid_access(r, off, width))
		return -1;
	if (r->io)
		return sys_inw(r->base + off, value) != OK;
	*value = *(volatile uint32_t *)(r->mmio + off);
	return 0;
}

static int
reg_write(void *ctx, unsigned off, unsigned width, uint32_t value)
{
	struct regs *r = ctx;
	if (!valid_access(r, off, width))
		return -1;
	if (r->io)
		return sys_outw(r->base + off, value) != OK;
	*(volatile uint32_t *)(r->mmio + off) = value;
	return 0;
}

static int
cfg_read(void *ctx, unsigned off, unsigned width, uint32_t *value)
{
	struct regs *r = ctx;
	if ((width != 2 && width != 4) || (off & (width - 1)) ||
	    off > 256 - width)
		return -1;
	if (width == 2)
		*value = pci_attr_r16(r->devind, off);
	else
		*value = pci_attr_r32(r->devind, off);
	return 0;
}

static int
cfg_write(void *ctx, unsigned off, unsigned width, uint32_t value)
{
	struct regs *r = ctx;
	if ((width != 1 && width != 2 && width != 4) ||
	    (off & (width - 1)) || off > 256 - width)
		return -1;
	if (width == 1)
		pci_attr_w8(r->devind, off, value);
	else if (width == 2)
		pci_attr_w16(r->devind, off, value);
	else
		pci_attr_w32(r->devind, off, value);
	return 0;
}

static int
delay_ms(void *UNUSED(ctx))
{
	return micro_delay(1000) != OK;
}

static const char *
result_name(enum usb2_result result)
{
	switch (result) {
	case USB2_OK: return "ok";
	case USB2_INVALID: return "invalid register geometry";
	case USB2_IO: return "register/configuration I/O or verification";
	case USB2_TIMEOUT: return "controller timeout";
	case USB2_FIRMWARE: return "firmware ownership refused";
	case USB2_NO_DEVICE: return "port disconnected";
	case USB2_PORT_BUSY: return "controller/port not quiesced";
	case USB2_OVERCURRENT: return "port overcurrent";
	case USB2_COMPANION: return "requires companion UHCI";
	case USB2_PENDING: return "transfer pending";
	case USB2_TRANSFER: return "transfer failed";
	case USB2_UNSUPPORTED: return "port speed/routing unsupported";
	case USB2_NOT_FOUND: return "descriptor not found";
	default: return "unknown";
	}
}

/* pci_reserve_ok grants BAR/IRQ privileges even when called again
 * by the same endpoint. Avoid duplicating grants during the multiple
 * read-only preflight, controller reset and root-port passes. */
static int
reserve_once(int devind)
{
	unsigned i;
	int r;
	for (i = 0; i < nr_reserved; i++)
		if (reserved[i] == devind)
			return OK;
	if (nr_reserved >= sizeof(reserved) / sizeof(reserved[0]))
		return ENOSPC;
	r = pci_reserve_ok(devind);
	if (r == OK)
		reserved[nr_reserved++] = devind;
	return r;
}

static int
attach_one(int devind, uint16_t vendor, uint16_t device,
	enum usb2_kind kind, int reset, unsigned port, struct usb2_info *inspection)
{
	struct regs r = {0};
	struct usb2_info result;
	struct usb2_port_info port_result;
	struct usb2_bus bus = {
		.ctx = &r, .read = reg_read, .write = reg_write,
		.cfg_read = cfg_read, .cfg_write = cfg_write, .delay_ms = delay_ms
	};
	enum usb2_result rc;
	struct usb2_ehci_page *page;
	void *mapping = NULL;
	phys_bytes physical;
	uint16_t command;
	uint32_t raw_bar;
	int bar, cleanup = OK;

	r.devind = devind;
	if (reserve_once(devind) != OK) {
		printf("usb2hcd: %04x:%04x reservation refused\n",
		    (unsigned)vendor, (unsigned)device);
		return EBUSY;
	}
	bar = kind == USB2_EHCI ? PCI_BAR : PCI_BAR_5;
	if (pci_get_bar(devind, bar, &r.base, &r.size, &r.io) != OK ||
	    !usb2_valid_bar(kind, r.base, r.size, r.io)) {
		printf("usb2hcd: %04x:%04x invalid BAR\n",
		    (unsigned)vendor, (unsigned)device);
		return EINVAL;
	}
	raw_bar = pci_attr_r32(devind, bar);
	if ((r.io && (!(raw_bar & PCI_BAR_IO) ||
	    (raw_bar & PCI_BAR_IO_MASK) != r.base)) ||
	    (!r.io && ((raw_bar & (PCI_BAR_IO | PCI_BAR_TYPE)) != PCI_TYPE_32 ||
	    (raw_bar & PCI_BAR_MEM_MASK) != r.base))) {
		printf("usb2hcd: %04x:%04x unsupported raw BAR\n",
		    (unsigned)vendor, (unsigned)device);
		return EINVAL;
	}
	command = pci_attr_r16(devind, PCI_CR);
	/* Firmware must already have enabled the resource. Do not silently
	 * enable PCI decoding or bus master access during an inspection. */
	if (command == 0xffffU ||
	    !(command & (r.io ? PCI_CR_IO_EN : PCI_CR_MEM_EN))) {
		printf("usb2hcd: %04x:%04x PCI decode disabled\n",
		    (unsigned)vendor, (unsigned)device);
		return EIO;
	}
	if (!r.io) {
		mapping = vm_map_phys(SELF, (void *)(uintptr_t)r.base, r.size);
		if (mapping == MAP_FAILED) {
			printf("usb2hcd: %04x:%04x cannot map BAR\n",
			    (unsigned)vendor, (unsigned)device);
			return EIO;
		}
		r.mmio = mapping;
	}
	if (port)
		rc = usb2_port_reset(&bus, kind, r.size, port, &port_result);
	else
		rc = reset ? usb2_reset(&bus, kind, r.size, &result) :
		    usb2_inspect(&bus, kind, r.size, &result);
	/* Opt-in descriptor construction after a selected high-speed reset.
	 * No DMA or register pointer is installed; ordinary VM allocation is
	 * not safe to publish to hardware until crash-proof pinning exists. */
	if (port && rc == USB2_OK && options.prepare_descriptor) {
		if (kind != USB2_EHCI || port_result.speed != USB2_SPEED_HIGH)
			rc = USB2_UNSUPPORTED;
		else {
			page = alloc_contig(sizeof(*page), AC_ALIGN4K, &physical);
			if (!page)
				rc = USB2_IO;
			else {
				rc = usb2_ehci_prepare(&bus, r.size, port, page,
				    (uint32_t)physical);
				if (rc == USB2_OK)
					printf("usb2hcd: EHCI GET_DESCRIPTOR queue prepared; DMA activation blocked (no persistent lease)\n");
				if (free_contig(page, sizeof(*page)) != OK)
					rc = USB2_IO;
			}
		}
	}
	if (!r.io)
		cleanup = vm_unmap_phys(SELF, mapping, r.size);
	if (port) {
		const char *speed = port_result.speed == USB2_SPEED_HIGH ? "high" :
		    port_result.speed == USB2_SPEED_FULL ? "full" :
		    port_result.speed == USB2_SPEED_LOW ? "low" : "none";
		printf("usb2hcd: %04x:%04x port=%u reset result=%s speed=%s status=%lx unmap=%d\n",
		    (unsigned)vendor, (unsigned)device, port, result_name(rc),
		    speed, (unsigned long)port_result.status, cleanup);
		/* Companion routing is not a successful EHCI reset. No actual
		 * descriptor/control transfer was made on either controller. */
		return rc == USB2_OK && cleanup == OK ? OK : EIO;
	}
	if (rc != USB2_OK || cleanup != OK) {
		printf("usb2hcd: %04x:%04x %s failed: %s (%d), unmap=%d\n",
		    (unsigned)vendor, (unsigned)device,
		    kind == USB2_EHCI ? "EHCI" : "UHCI",
		    result_name(rc), (int)rc, cleanup);
		return EIO;
	}

	if (inspection != NULL)
		*inspection = result;
	printf("usb2hcd: %04x:%04x %s %s ports=%u connected=%lx enabled=%lx companion=%lx halted=%d irq=%u\n",
	    (unsigned)vendor, (unsigned)device,
	    kind == USB2_EHCI ? "EHCI" : "UHCI",
	    reset ? "reset" : "inspect", result.ports,
	    (unsigned long)result.connected, (unsigned long)result.enabled,
	    (unsigned long)result.companion, result.halted,
	    (unsigned)pci_attr_r8(devind, PCI_ILR));
	return OK;
}

static int
sef_cb_init(int type, sef_init_info_t *UNUSED(info))
{
	unsigned count = 0, failures = 0, ehci = 0, uhci = 0;
	unsigned ehci_found = 0, uhci_found = 0, ehci_failures = 0;
	unsigned port_matches = 0, port_mode;
	int present, devind, reset, pass, port_devind = -1;
	enum usb2_kind port_kind = USB2_NONE;
	struct usb2_info observed;
	uint16_t vendor, device;
	uint32_t class_code;
	enum usb2_kind kind, target;

	/* Automatic restart is inspection-only, even if RS preserves the
	 * old argument vector. Live update is deliberately unsupported. */
	if (type == SEF_INIT_LU)
		return ENOSYS;
	reset = type == SEF_INIT_FRESH && options.reset;
	port_mode = reset && options.port;
	nr_reserved = 0;
	pci_init();

	/* A guest qualification requiring both kinds must not reset a
	 * partial topology even if an image or QEMU command is wrong. */
	for (present = pci_first_dev(&devind, &vendor, &device); present == 1;
	    present = pci_next_dev(&devind, &vendor, &device)) {
		class_code = pci_attr_r32(devind, PCI_REV) >> 8;
		kind = usb2_match(vendor, device, class_code);
		if (kind == USB2_EHCI)
			ehci_found++;
		else if (kind == USB2_UHCI)
			uhci_found++;
		if (port_mode && kind != USB2_NONE && device == options.product) {
			port_matches++;
			port_devind = devind;
			port_kind = kind;
		}
	}
	if (present != 0 || (options.require_both && (!ehci_found || !uhci_found)))
		return ENXIO;

	/* A port test selects one unique PCI product instance. Preflight
	 * every matching controller by inspection before any resets so
	 * a busy or invalid BAR, bad port number, or missing companion
	 * cannot begin a partly configured port-qualification run. */
	if (port_mode) {
		if (port_matches != 1 || ehci_found != 1 ||
		    (options.prepare_descriptor && port_kind != USB2_EHCI))
			return EINVAL;
		for (present = pci_first_dev(&devind, &vendor, &device);
		    present == 1;
		    present = pci_next_dev(&devind, &vendor, &device)) {
			kind = usb2_match(vendor, device,
			    pci_attr_r32(devind, PCI_REV) >> 8);
			if (kind == USB2_NONE)
				continue;
			if (attach_one(devind, vendor, device, kind, 0, 0,
			    &observed) != OK)
				return EIO;
			if ((devind == port_devind && options.port > observed.ports) ||
			    (kind == USB2_EHCI && observed.companions != uhci_found))
				return EINVAL;
		}
		if (present != 0)
			return EIO;
	}

	/* Quiesce EHCI and obtain its legacy ownership before touching
	 * companion UHCI functions. If an EHCI refuses handoff, do not
	 * make legacy-companion assumptions: leave all UHCIs untouched. */
	for (pass = 0; pass < 2; pass++) {
		target = pass == 0 ? USB2_EHCI : USB2_UHCI;
		for (present = pci_first_dev(&devind, &vendor, &device);
		    present == 1;
		    present = pci_next_dev(&devind, &vendor, &device)) {
			class_code = pci_attr_r32(devind, PCI_REV) >> 8;
			kind = usb2_match(vendor, device, class_code);
			if (kind != target)
				continue;
			count++;
			if (reset && kind == USB2_UHCI && ehci_failures) {
				printf("usb2hcd: %04x:%04x companion left untouched after EHCI failure\n",
				    (unsigned)vendor, (unsigned)device);
				failures++;
			} else if (attach_one(devind, vendor, device, kind, reset, 0, NULL) != OK) {
				failures++;
				if (kind == USB2_EHCI)
					ehci_failures++;
			} else if (kind == USB2_EHCI)
				ehci++;
			else
				uhci++;
		}
		if (present != 0)
			return EIO;
	}
	printf("usb2hcd: %s complete controllers=%u failures=%u ehci=%u uhci=%u (no DMA/IRQ/USB enumeration)\n",
	    reset ? "reset" : "inspect", count, failures, ehci, uhci);
	if (options.require_both && (!ehci || !uhci))
		return ENXIO;
	if (!count || failures)
		return count ? EIO : ENXIO;
	if (port_mode)
		return attach_one(port_devind, 0x8086, options.product, port_kind,
		    0, options.port, NULL);
	return OK;
}

static void
on_signal(int signo)
{
	/* No live DMA allocations or IRQ hooks exist. BAR mappings were already
	 * released at initialization, and RS releases PCI reservations. */
	if (signo == SIGTERM)
		sef_exit(0);
}

int
main(int argc, char **argv)
{
	message msg;
	int status;

	/* No port or controller reset without explicit startup options. */
	if (!usb2_parse_options(argc, argv, &options))
		return 1;

	sef_setcb_init_fresh(sef_cb_init);
	sef_setcb_init_restart(sef_cb_init);
	sef_setcb_init_lu(sef_cb_init_fail);
	sef_setcb_signal_handler(on_signal);
	sef_startup();

	/* No data plane is advertised until schedules and USB IPC exist. */
	for (;;) {
		if (sef_receive_status(ANY, &msg, &status) != OK)
			continue;
		if (!is_ipc_notify(status)) {
			msg.m_type = ENOSYS;
			(void)ipc_sendnb(msg.m_source, &msg);
		}
	}
}
