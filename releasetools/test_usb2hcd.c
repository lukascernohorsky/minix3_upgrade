/* Controller stage fixtures exercise the production callback-driven logic. */
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "usb2.h"

struct fixture {
	uint32_t reg[1024], cfg[64];
	unsigned kind, op, elapsed, writes, regwrites, cfgwrites;
	unsigned violation, stuck_bios, stuck_halt, stuck_reset, stuck_master;
};

static uint32_t
reg_get(struct fixture *f, unsigned off)
{
	if (f->kind == USB2_EHCI)
		return f->reg[off/4];
	return f->reg[off/2];
}

static void
reg_set(struct fixture *f, unsigned off, uint32_t value)
{
	if (f->kind == USB2_EHCI)
		f->reg[off/4] = value;
	else
		f->reg[off/2] = value;
}

static int
read_reg(void *ctx, unsigned off, unsigned width, uint32_t *value)
{
	struct fixture *f = ctx;
	assert(width == (f->kind == USB2_EHCI ? 4U : 2U));
	assert(off + width <= (f->kind == USB2_EHCI ? 0x1000U : 0x20U));
	assert(!(off & (width - 1)));
	*value = reg_get(f, off);
	return 0;
}

static int
write_reg(void *ctx, unsigned off, unsigned width, uint32_t value)
{
	struct fixture *f = ctx;
	unsigned cmd = f->op, sts = f->op + width, intr = f->op + 2 * width;
	uint32_t halted = f->kind == USB2_EHCI ? 0x1000 : 0x20;
	assert(width == (f->kind == USB2_EHCI ? 4U : 2U));
	assert(off == cmd || off == sts || off == intr);
	assert(!(off == cmd && (value & 1))); /* Never starts controller. */
	assert(!(off == intr && value));      /* Never enables interrupts. */
	if (f->kind == USB2_EHCI)
		assert(!(f->cfg[0x40/4] & 0x10000U)); /* no BIOS ownership */
	f->writes++;
	f->regwrites++;
	if (off == cmd) {
		reg_set(f, off, value);
		if (!f->stuck_halt)
			reg_set(f, sts, reg_get(f, sts) | halted);
		if (value & 2) {
			assert(!(f->cfg[1] & 4)); /* reset with mastering OFF */
			if (!f->stuck_reset)
				reg_set(f, cmd, 0);
		}
	} else if (off == sts)
		reg_set(f, sts, reg_get(f, sts) & ~value);
	else
		reg_set(f, off, value);
	return 0;
}

static int
read_cfg(void *ctx, unsigned off, unsigned width, uint32_t *value)
{
	struct fixture *f = ctx;
	assert(off < 256 && (width == 2 || width == 4));
	*value = f->cfg[off/4] >> ((off % 4) * 8);
	if (width == 2)
		*value &= 0xffff;
	return 0;
}

static int
write_cfg(void *ctx, unsigned off, unsigned width, uint32_t value)
{
	struct fixture *f = ctx;
	assert(off == 4 || off == 0x43 || off == 0x44 || off == 0xc0);
	uint32_t mask = width == 1 ? 0xffU : width == 2 ? 0xffffU : UINT32_MAX;
	unsigned shift = (off % 4) * 8;
	f->writes++;
	f->cfgwrites++;
	if (off == 4) {
		assert(!(value & 4)); /* No enabling bus mastering. */
		if (f->stuck_master)
			value |= 4;
	}
	f->cfg[off/4] = (f->cfg[off/4] & ~(mask << shift)) |
	    ((value & mask) << shift);
	return 0;
}

static int
delay(void *ctx)
{
	struct fixture *f = ctx;
	f->elapsed++;
	if (f->elapsed == 3 && !f->stuck_bios &&
	    (f->cfg[0x40/4] & 0x1000000))
		f->cfg[0x40/4] &= ~0x10000U;
	return 0;
}

static struct usb2_bus
setup(struct fixture *f, enum usb2_kind kind)
{
	memset(f, 0, sizeof(*f));
	f->kind = kind;
	f->cfg[1] = 7; /* enabled decode and busmaster, latter must be cleared */
	if (kind == USB2_EHCI) {
		f->op = 0x20;
		f->reg[0] = 0x01000020;  /* EHCI 1.0, caplen 0x20 */
		f->reg[1] = 3;           /* three ports */
		f->reg[2] = 0x4000;      /* EECP 0x40 */
		f->cfg[0x40/4] = 0x10001; /* BIOS-owned legacy capability */
		f->cfg[0x44/4] = 0xe011;  /* SMI enables */
		reg_set(f, f->op, 0x31);  /* firmware schedules active */
		reg_set(f, f->op + 4, 0);
		reg_set(f, f->op + 0x44, 5);
		reg_set(f, f->op + 0x48, 0x2001);
	} else {
		f->cfg[0xc0/4] = 0x20b0;
		reg_set(f, 0, 1);
		reg_set(f, 0x10, 0x85);
		reg_set(f, 0x12, 0x80);
	}
	return (struct usb2_bus){f, read_reg, write_reg, read_cfg, write_cfg, delay};
}

int main(void)
{
	struct fixture f;
	struct usb2_bus bus;
	struct usb2_info info;

	assert(usb2_match(0x8086, 0x27cc, 0x0c0320) == USB2_EHCI);
	assert(usb2_match(0x8086, 0x27c8, 0x0c0300) == USB2_UHCI);
	assert(usb2_match(0x8086, 0x2939, 0x0c0300) == USB2_UHCI);
	assert(usb2_match(0x8086, 0x293c, 0x0c0320) == USB2_EHCI);
	assert(usb2_match(0x8086, 0x27cc, 0x0c0300) == USB2_NONE);
	assert(usb2_match(0x8086, 0x1234, 0x0c0320) == USB2_NONE);
	assert(usb2_match(0x1234, 0x27cc, 0x0c0320) == USB2_NONE);
	assert(usb2_valid_bar(USB2_UHCI, 0xc040, 0x20, 1));
	assert(usb2_valid_bar(USB2_EHCI, 0xfebf0000, 0x1000, 0));
	assert(!usb2_valid_bar(USB2_UHCI, 0x10000, 0x20, 1));
	assert(!usb2_valid_bar(USB2_UHCI, 0xc040, 0x10, 1));
	assert(!usb2_valid_bar(USB2_UHCI, 0xc040, 0x20, 0));
	assert(!usb2_valid_bar(USB2_EHCI, 0xfebf0040, 0x1000, 0));
	assert(!usb2_valid_bar(USB2_EHCI, 0xfebf0000, 0x1000, 1));

	bus = setup(&f, USB2_EHCI);
	assert(usb2_inspect(&bus, USB2_EHCI, 0x1000, &info) == USB2_OK);
	assert(info.ports == 3 && info.connected == 3 && info.enabled == 1);
	assert(info.companion == 2 && !info.halted && !f.writes);
	assert(usb2_reset(&bus, USB2_EHCI, 0x1000, &info) == USB2_OK);
	assert(info.halted && !(f.cfg[1] & 4) && !(f.cfg[0x44/4] & 0xe011));
	assert(f.elapsed == 3 && f.writes > 0);

	bus = setup(&f, USB2_EHCI);
	f.stuck_bios = 1;
	assert(usb2_reset(&bus, USB2_EHCI, 0x1000, &info) == USB2_FIRMWARE);
	assert(f.elapsed == 1000 && !f.regwrites && f.cfgwrites == 2);
	assert((f.cfg[1] & 4) && !(f.cfg[0x40/4] & 0x1000000));

	bus = setup(&f, USB2_EHCI);
	f.cfg[0x40/4] = 0x4002; /* cycle to self */
	assert(usb2_reset(&bus, USB2_EHCI, 0x1000, &info) == USB2_INVALID);
	assert(!f.writes && !f.elapsed);

	bus = setup(&f, USB2_EHCI);
	f.reg[2] = 0xfc00;
	f.cfg[0xfc/4] = 1; /* legacy capability without room for second dword */
	assert(usb2_reset(&bus, USB2_EHCI, 0x1000, &info) == USB2_INVALID);
	assert(!f.writes);

	bus = setup(&f, USB2_EHCI);
	f.reg[0] = 0x010000fc;
	assert(usb2_inspect(&bus, USB2_EHCI, 0x100, &info) == USB2_INVALID);
	assert(!f.writes);

	bus = setup(&f, USB2_EHCI);
	f.stuck_halt = 1;
	assert(usb2_reset(&bus, USB2_EHCI, 0x1000, &info) == USB2_TIMEOUT);
	assert(f.elapsed == 103 && !(f.cfg[1] & 4));

	bus = setup(&f, USB2_EHCI);
	f.stuck_reset = 1;
	assert(usb2_reset(&bus, USB2_EHCI, 0x1000, &info) == USB2_TIMEOUT);
	assert(f.elapsed == 503 && !(f.cfg[1] & 4));

	bus = setup(&f, USB2_EHCI);
	f.stuck_master = 1;
	assert(usb2_reset(&bus, USB2_EHCI, 0x1000, &info) == USB2_IO);
	assert(!(reg_get(&f, f.op) & 2));

	bus = setup(&f, USB2_UHCI);
	assert(usb2_inspect(&bus, USB2_UHCI, 0x20, &info) == USB2_OK);
	assert(info.ports == 2 && info.connected == 1 && info.enabled == 1);
	assert(!info.halted && !f.writes);
	assert(usb2_reset(&bus, USB2_UHCI, 0x20, &info) == USB2_OK);
	assert(info.halted && !(f.cfg[1] & 4) && !f.cfg[0xc0/4]);

	bus = setup(&f, USB2_UHCI);
	reg_set(&f, 0x12, 0); /* absent/invalid companion root port */
	assert(usb2_reset(&bus, USB2_UHCI, 0x20, &info) == USB2_INVALID);
	assert(!f.writes);
	puts("USB2 PCI/BAR, inspect, ownership, reset and timeout fixtures passed");
	return 0;
}
