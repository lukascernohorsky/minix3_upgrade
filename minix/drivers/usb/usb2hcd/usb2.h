/* Native x86 USB 2.0 controller attachment/reset stage. No DMA schedules. */
#ifndef MINIX_USB2_HCD_H
#define MINIX_USB2_HCD_H

#include <stdint.h>

enum usb2_kind { USB2_NONE, USB2_UHCI, USB2_EHCI };
enum usb2_result {
	USB2_OK, USB2_INVALID, USB2_IO, USB2_TIMEOUT, USB2_FIRMWARE,
	USB2_NO_DEVICE, USB2_PORT_BUSY, USB2_OVERCURRENT, USB2_COMPANION,
	USB2_UNSUPPORTED
};

/* The register backend validates the BAR and every width/offset. No callback
 * has to be provided for DMA, IRQ registration, or any other device. */
struct usb2_bus {
	void *ctx;
	int (*read)(void *, unsigned, unsigned, uint32_t *);
	int (*write)(void *, unsigned, unsigned, uint32_t);
	int (*cfg_read)(void *, unsigned, unsigned, uint32_t *);
	int (*cfg_write)(void *, unsigned, unsigned, uint32_t);
	int (*delay_ms)(void *);
};

struct usb2_info {
	unsigned opbase;
	unsigned ports;
	unsigned eecp;
	unsigned power_control, companions;
	uint32_t connected;
	uint32_t enabled;
	uint32_t companion;
	int halted;
};

struct usb2_options {
	unsigned product, port;
	int reset, require_both;
};

/* Parse explicit service arguments only, no boot monitor inheritance. */
int usb2_parse_options(int, char *const *, struct usb2_options *);

enum usb2_speed { USB2_SPEED_NONE, USB2_SPEED_LOW, USB2_SPEED_FULL,
	USB2_SPEED_HIGH };

struct usb2_port_info {
	unsigned port;	/* one-based root hub port */
	enum usb2_speed speed;
	uint32_t status;
};

enum usb2_result usb2_port_reset(const struct usb2_bus *, enum usb2_kind,
	uint32_t, unsigned, struct usb2_port_info *);

enum usb2_kind usb2_match(uint16_t, uint16_t, uint32_t);
int usb2_valid_bar(enum usb2_kind, uint32_t, uint32_t, int);
enum usb2_result usb2_inspect(const struct usb2_bus *, enum usb2_kind,
	uint32_t, struct usb2_info *);
enum usb2_result usb2_reset(const struct usb2_bus *, enum usb2_kind,
	uint32_t, struct usb2_info *);

#endif
