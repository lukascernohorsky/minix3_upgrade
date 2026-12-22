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

static int reset_requested, require_both;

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
	default: return "unknown";
	}
}

static int
attach_one(int devind, uint16_t vendor, uint16_t device,
	enum usb2_kind kind, int reset)
{
	struct regs r = {0};
	struct usb2_info result;
	struct usb2_bus bus = {
		.ctx = &r, .read = reg_read, .write = reg_write,
		.cfg_read = cfg_read, .cfg_write = cfg_write, .delay_ms = delay_ms
	};
	enum usb2_result rc;
	uint16_t command;
	uint32_t raw_bar;
	int bar, cleanup = OK;

	r.devind = devind;
	if (pci_reserve_ok(devind) != OK) {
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
		r.mmio = vm_map_phys(SELF, (void *)(uintptr_t)r.base, r.size);
		if (r.mmio == MAP_FAILED) {
			printf("usb2hcd: %04x:%04x cannot map BAR\n",
			    (unsigned)vendor, (unsigned)device);
			return EIO;
		}
	}
	rc = reset ? usb2_reset(&bus, kind, r.size, &result) :
	    usb2_inspect(&bus, kind, r.size, &result);
	if (!r.io)
		cleanup = vm_unmap_phys(SELF, (void *)r.mmio, r.size);
	if (rc != USB2_OK || cleanup != OK) {
		printf("usb2hcd: %04x:%04x %s failed: %s (%d), unmap=%d\n",
		    (unsigned)vendor, (unsigned)device,
		    kind == USB2_EHCI ? "EHCI" : "UHCI",
		    result_name(rc), (int)rc, cleanup);
		return EIO;
	}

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
	int present, devind, reset, pass;
	uint16_t vendor, device;
	uint32_t class_code;
	enum usb2_kind kind, target;

	/* Automatic restart is inspection-only, even if RS preserves the
	 * old argument vector. Live update is deliberately unsupported. */
	if (type == SEF_INIT_LU)
		return ENOSYS;
	reset = type == SEF_INIT_FRESH && reset_requested;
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
	}
	if (present != 0 || (require_both && (!ehci_found || !uhci_found)))
		return ENXIO;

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
			} else if (attach_one(devind, vendor, device, kind, reset) != OK) {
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
	if (require_both && (!ehci || !uhci))
		return ENXIO;
	return count ? (failures ? EIO : OK) : ENXIO;
}

static void
on_signal(int signo)
{
	/* No DMA allocations or IRQ hooks exist. BAR mappings were already
	 * released at initialization, and RS releases PCI reservations. */
	if (signo == SIGTERM)
		sef_exit(0);
}

int
main(int argc, char **argv)
{
	message msg;
	int status, i, reset_seen = 0;

	/* Accept only an explicit service argument; unlike env_parse this
	 * cannot inherit a reset policy from boot monitor parameters. */
	for (i = 1; i < argc; i++) {
		if (!reset_seen && (strcmp(argv[i], "reset=1") == 0 ||
		    strcmp(argv[i], "reset=0") == 0)) {
			reset_requested = argv[i][6] == '1';
			reset_seen = 1;
		} else if (!require_both && strcmp(argv[i], "require=both") == 0)
			require_both = 1;
		else
			return 1;
	}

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
