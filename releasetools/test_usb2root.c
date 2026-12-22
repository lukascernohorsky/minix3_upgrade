/* Fixtures exercise the production port-reset logic over real register
 * semantics: selected port only, W1C protections, companion routing. */
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "usb2.h"

struct fake {
	enum usb2_kind kind;
	uint32_t regs[1024], cfg[64];
	unsigned width, op, selected, ticks, writes, port_writes;
	unsigned reset_begin, reset_end, resets, routed;
	int high_speed, stuck_reset, refuse_enable, refuse_owner;
	int fail_delay_at, disconnect_at, overcurrent_at, early_clear_at;
};

static uint32_t
regval(struct fake *f, unsigned off)
{
	return f->regs[off / f->width];
}

static void
setval(struct fake *f, unsigned off, uint32_t v)
{
	f->regs[off / f->width] = v;
}

static int
read_cb(void *ctx, unsigned off, unsigned width, uint32_t *value)
{
	struct fake *f = ctx;
	assert(width == f->width && !(off & (width - 1)));
	assert(off + width <= (f->kind == USB2_EHCI ? 0x1000U : 0x20U));
	*value = regval(f, off);
	return 0;
}

static int
write_cb(void *ctx, unsigned off, unsigned width, uint32_t value)
{
	struct fake *f = ctx;
	uint32_t old, reset, w1c, control, next;
	assert(width == f->width);
	/* Port reset must not program any command, interrupt, DMA, or
	 * other port register. */
	assert(off == f->selected ||
	    (f->kind == USB2_EHCI && off == f->op + 0x40));
	f->writes++;
	if (off != f->selected) {
		assert(!(value & ~1U));
		setval(f, off, value);
		f->routed = value;
		return 0;
	}
	f->port_writes++;
	old = regval(f, off);
	reset = f->kind == USB2_EHCI ? 0x100U : 0x200U;
	w1c = f->kind == USB2_EHCI ? 0x2aU : 0x80aU;
	control = f->kind == USB2_EHCI ? (0x700000U | 0xf000U | reset | 4U) :
	    (reset | 4U);
	assert(!(value & w1c));
	assert(!(value & ~control));
	next = (old & ~control) | (value & control);
	if (f->kind == USB2_EHCI && f->refuse_owner)
		next &= ~0x2000U;
	if (!(old & reset) && (value & reset)) {
		f->reset_begin = f->ticks;
		f->resets++;
	}
	if ((old & reset) && !(value & reset)) {
		if (f->stuck_reset)
			next |= reset;
		else {
			f->reset_end = f->ticks;
			if (f->kind == USB2_EHCI && f->high_speed && (old & 1))
				next |= 4U; /* EHCI enables high-speed device. */
		}
	}
	if (f->kind == USB2_UHCI && f->refuse_enable)
		next &= ~4U;
	setval(f, off, next);
	return 0;
}

static int
cfg_read_cb(void *ctx, unsigned off, unsigned width, uint32_t *value)
{
	struct fake *f = ctx;
	assert(width == 2 || width == 4);
	assert(off < 256);
	*value = f->cfg[off / 4] >> ((off % 4) * 8);
	if (width == 2)
		*value &= 0xffffU;
	return 0;
}

static int
cfg_write_cb(void *ctx, unsigned off, unsigned width, uint32_t value)
{
	(void)ctx; (void)off; (void)width; (void)value;
	assert(!"root-port routine must not change PCI configuration");
	return -1;
}

static int
delay_cb(void *ctx)
{
	struct fake *f = ctx;
	uint32_t v = regval(f, f->selected);
	f->ticks++;
	if ((int)f->ticks == f->fail_delay_at)
		return -1;
	if ((int)f->ticks == f->disconnect_at)
		v &= ~1U;
	if ((int)f->ticks == f->overcurrent_at)
		v |= f->kind == USB2_EHCI ? 0x10U : 0x400U;
	if ((int)f->ticks == f->early_clear_at)
		v &= ~(f->kind == USB2_EHCI ? 0x100U : 0x200U);
	setval(f, f->selected, v);
	return 0;
}

static struct usb2_bus
setup(struct fake *f, enum usb2_kind kind, unsigned port)
{
	memset(f, 0, sizeof(*f));
	f->kind = kind;
	f->width = kind == USB2_EHCI ? 4 : 2;
	f->cfg[1] = kind == USB2_EHCI ? 2 : 1; /* decoding, no mastering */
	if (kind == USB2_EHCI) {
		f->op = 0x20;
		f->selected = f->op + 0x44 + 4*(port-1);
		f->high_speed = 1;
		setval(f, 0, 0x01000020);
		setval(f, 4, 0x3012); /* two ports, PPC, three companions */
		setval(f, 8, 0);
		setval(f, f->op+4, 0x1000);
		setval(f, f->selected, 0x102b); /* connected and all W1C set */
	} else {
		f->selected = 0x10 + 2*(port-1);
		setval(f, 2, 0x20);
		setval(f, 0x10, 0x80);
		setval(f, 0x12, 0x80);
		setval(f, f->selected, 0x88b);
	}
	return (struct usb2_bus){f, read_cb, write_cb, cfg_read_cb,
	    cfg_write_cb, delay_cb};
}

static void
test_options(void)
{
	struct usb2_options o;
	char *inspect[] = {"usb2hcd"};
	char *reset[] = {"usb2hcd", "require=both", "reset=1"};
	char *valid[] = {"usb2hcd", "port=2", "controller=27CC", "reset=1", "require=both"};
	char *bad[][5] = {
		{"usb2hcd", "port=1", "controller=27cc", "reset=0", "require=both"},
		{"usb2hcd", "port=1", "controller=27cc", "reset=1", "require=any"},
		{"usb2hcd", "port=0", "controller=27cc", "reset=1", "require=both"},
		{"usb2hcd", "port=16", "controller=27cc", "reset=1", "require=both"},
		{"usb2hcd", "port=-1", "controller=27cc", "reset=1", "require=both"},
		{"usb2hcd", "port=1", "controller=27ccxxx", "reset=1", "require=both"},
		{"usb2hcd", "port=1", "controller=27zz", "reset=1", "require=both"},
		{"usb2hcd", "port=1", "controller=27cc", "reset=1", "reset=1"},
		{"usb2hcd", "port=1", "controller=27cc", "require=both", "require=both"},
	};
	char *prepare[] = {"usb2hcd", "port=2", "controller=27CC",
	    "reset=1", "require=both", "prepare=descriptor", "prepare=descriptor"};
	char *prepare_only[] = {"usb2hcd", "prepare=descriptor"};
	unsigned i;
	assert(!usb2_parse_options(2, prepare_only, &o));
	assert(usb2_parse_options(6, prepare, &o) && o.prepare_descriptor);
	assert(!usb2_parse_options(7, prepare, &o));
	assert(usb2_parse_options(1, inspect, &o));
	assert(!o.reset && !o.port && !o.product && !o.prepare_descriptor);
	assert(usb2_parse_options(3, reset, &o));
	assert(o.reset && !o.port && !o.product && o.require_both);
	assert(usb2_parse_options(5, valid, &o));
	assert(o.reset && o.require_both && o.port == 2 && o.product == 0x27cc);
	for (i = 0; i < sizeof(bad)/sizeof(bad[0]); i++)
		assert(!usb2_parse_options(5, bad[i], &o));
	assert(!usb2_parse_options(4, valid, &o)); /* no require=both */
	assert(!usb2_parse_options(3, valid, &o)); /* no reset */
}

int main(void)
{
	struct fake f;
	struct usb2_bus b;
	struct usb2_port_info r;

	test_options();

	b = setup(&f, USB2_EHCI, 1);
	assert(usb2_port_reset(&b, USB2_EHCI, 0x1000, 1, &r) == USB2_OK);
	assert(r.speed == USB2_SPEED_HIGH && r.port == 1 && (r.status & 5)==5);
	assert(f.routed && f.resets == 1 && f.reset_end-f.reset_begin >= 50);
	assert((r.status & 0x2a)==0x2a && !regval(&f, f.selected+4));
	assert(!(f.cfg[1] & 4) && regval(&f, f.op)==0);

	b = setup(&f, USB2_EHCI, 2);
	setval(&f, f.selected, 0x2b); /* power initially off */
	assert(usb2_port_reset(&b, USB2_EHCI, 0x1000, 2, &r) == USB2_OK);
	assert((r.status & 0x1000) && r.speed == USB2_SPEED_HIGH);
	assert(f.reset_begin >= 200 && !regval(&f, f.selected-4));

	b = setup(&f, USB2_UHCI, 2);
	assert(usb2_port_reset(&b, USB2_UHCI, 0x20, 2, &r) == USB2_OK);
	assert(r.speed == USB2_SPEED_FULL && (r.status & 5)==5);
	assert(f.resets == 1 && f.reset_end-f.reset_begin >= 50);
	assert((r.status & 0x80a)==0x80a && regval(&f, 0x10)==0x80);

	b = setup(&f, USB2_UHCI, 1);
	setval(&f, f.selected, regval(&f, f.selected) | 0x100);
	assert(usb2_port_reset(&b, USB2_UHCI, 0x20, 1, &r) == USB2_OK);
	assert(r.speed == USB2_SPEED_LOW);

	b = setup(&f, USB2_EHCI, 1);
	setval(&f, f.selected, regval(&f, f.selected) | 0x400);
	assert(usb2_port_reset(&b, USB2_EHCI, 0x1000, 1, &r) == USB2_COMPANION);
	assert(!f.resets && (r.status & 0x2000) && r.speed == USB2_SPEED_NONE);

	b = setup(&f, USB2_EHCI, 1);
	f.high_speed = 0;
	assert(usb2_port_reset(&b, USB2_EHCI, 0x1000, 1, &r) == USB2_COMPANION);
	assert(f.resets == 1 && (r.status & 0x2000) && f.routed);
	assert(r.speed == USB2_SPEED_NONE);

	b = setup(&f, USB2_EHCI, 1);
	f.high_speed = 0;
	setval(&f, 4, 0x12); /* no companions */
	assert(usb2_port_reset(&b, USB2_EHCI, 0x1000, 1, &r) == USB2_UNSUPPORTED);
	assert(!f.routed && !(regval(&f, f.selected) & 0x100));

	b = setup(&f, USB2_EHCI, 1);
	f.refuse_owner = 1;
	setval(&f, f.selected, regval(&f, f.selected) | 0x400);
	assert(usb2_port_reset(&b, USB2_EHCI, 0x1000, 1, &r) == USB2_TIMEOUT);
	assert(!f.routed && f.ticks <= 230 && !f.resets);

	b = setup(&f, USB2_EHCI, 1);
	f.cfg[1] |= 4; /* foreign DMA enabled, no writes */
	assert(usb2_port_reset(&b, USB2_EHCI, 0x1000, 1, &r) == USB2_PORT_BUSY);
	assert(!f.writes);
	f.cfg[1] &= ~4U;
	setval(&f, f.op+8, 1);
	assert(usb2_port_reset(&b, USB2_EHCI, 0x1000, 1, &r) == USB2_PORT_BUSY);
	assert(!f.writes);
	setval(&f, f.op+8, 0);
	assert(usb2_port_reset(&b, USB2_EHCI, 0x1000, 3, &r) == USB2_INVALID);
	assert(!f.writes);

	b = setup(&f, USB2_EHCI, 1);
	setval(&f, 8, 0x4000);
	f.cfg[0x40/4] = 0x00010001; /* firmware still owns controller */
	assert(usb2_port_reset(&b, USB2_EHCI, 0x1000, 1, &r) == USB2_FIRMWARE);
	assert(!f.writes);
	f.cfg[0x40/4] = 0x01000001; /* OS owns it, but SMI still enabled */
	f.cfg[0x44/4] = 1;
	assert(usb2_port_reset(&b, USB2_EHCI, 0x1000, 1, &r) == USB2_FIRMWARE);
	assert(!f.writes);
	f.cfg[0x44/4] = 0;
	assert(usb2_port_reset(&b, USB2_EHCI, 0x1000, 1, &r) == USB2_OK);

	b = setup(&f, USB2_UHCI, 1);
	f.cfg[0xc0/4] = 0x10; /* stray legacy SMI enable */
	assert(usb2_port_reset(&b, USB2_UHCI, 0x20, 1, &r) == USB2_FIRMWARE);
	assert(!f.writes);

	b = setup(&f, USB2_UHCI, 1);
	setval(&f, 0, 1); /* controller still running */
	assert(usb2_port_reset(&b, USB2_UHCI, 0x20, 1, &r) == USB2_PORT_BUSY);
	assert(!f.writes);

	b = setup(&f, USB2_EHCI, 1);
	f.disconnect_at = 130; /* during reset, before 50ms hold ends */
	assert(usb2_port_reset(&b, USB2_EHCI, 0x1000, 1, &r) == USB2_NO_DEVICE);
	assert(!f.routed && !(regval(&f, f.selected) & 0x100));

	b = setup(&f, USB2_UHCI, 1);
	f.overcurrent_at = 110;
	assert(usb2_port_reset(&b, USB2_UHCI, 0x20, 1, &r) == USB2_OVERCURRENT);
	assert(!(regval(&f, f.selected) & 0x200));

	b = setup(&f, USB2_UHCI, 1);
	f.refuse_enable = 1;
	assert(usb2_port_reset(&b, USB2_UHCI, 0x20, 1, &r) == USB2_TIMEOUT);
	assert(!((regval(&f, f.selected)) & 0x204));
	assert(f.ticks <= 270);

	b = setup(&f, USB2_EHCI, 1);
	f.stuck_reset = 1;
	assert(usb2_port_reset(&b, USB2_EHCI, 0x1000, 1, &r) == USB2_IO);
	assert(!f.routed && f.ticks <= 270);

	b = setup(&f, USB2_UHCI, 1);
	f.early_clear_at = 120;
	assert(usb2_port_reset(&b, USB2_UHCI, 0x20, 1, &r) == USB2_IO);
	assert(!(regval(&f, f.selected) & 0x204));

	b = setup(&f, USB2_EHCI, 1);
	f.fail_delay_at = 140;
	assert(usb2_port_reset(&b, USB2_EHCI, 0x1000, 1, &r) == USB2_IO);
	assert(!f.routed && !(regval(&f, f.selected) & 0x100));

	puts("USB2 root ports: power, bounded reset, speed, companion, W1C, refusal, cleanup fixtures passed");
	return 0;
}
