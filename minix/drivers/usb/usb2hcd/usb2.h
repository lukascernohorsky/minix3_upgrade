/* Native x86 USB 2.0 controller attachment/reset stage. No DMA schedules. */
#ifndef MINIX_USB2_HCD_H
#define MINIX_USB2_HCD_H

#include <stdint.h>

enum usb2_kind { USB2_NONE, USB2_UHCI, USB2_EHCI };
enum usb2_result {
	USB2_OK, USB2_INVALID, USB2_IO, USB2_TIMEOUT, USB2_FIRMWARE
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
	uint32_t connected;
	uint32_t enabled;
	uint32_t companion;
	int halted;
};

enum usb2_kind usb2_match(uint16_t, uint16_t, uint32_t);
int usb2_valid_bar(enum usb2_kind, uint32_t, uint32_t, int);
enum usb2_result usb2_inspect(const struct usb2_bus *, enum usb2_kind,
	uint32_t, struct usb2_info *);
enum usb2_result usb2_reset(const struct usb2_bus *, enum usb2_kind,
	uint32_t, struct usb2_info *);

#endif
