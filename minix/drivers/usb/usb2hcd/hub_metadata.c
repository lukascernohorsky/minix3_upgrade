/*
 * External USB 2.0 hub metadata, independently implemented from the
 * standard wire layouts. No USB class request, polling or hardware I/O.
 */
#include "usb2.h"

#define HUB_DESCRIPTOR_TYPE 0x29U
#define HUB_FIXED_HEADER_SIZE 7U
#define HUB_PORT_CONNECTION 0x0001U
#define HUB_PORT_ENABLE 0x0002U
#define HUB_PORT_SUSPEND 0x0004U
#define HUB_PORT_OVERCURRENT 0x0008U
#define HUB_PORT_RESET 0x0010U
#define HUB_PORT_POWER 0x0100U
#define HUB_PORT_LOW_SPEED 0x0200U
#define HUB_PORT_HIGH_SPEED 0x0400U

static uint16_t
little16(const uint8_t *p)
{
	return (uint16_t)(p[0] | ((uint16_t)p[1] << 8));
}

static unsigned
bitmap_bytes(unsigned ports)
{
	/* Bitmap bit zero is the hub; bits 1..ports describe its ports. */
	return (ports + 8U) / 8U;
}

enum usb2_result
usb2_decode_hub_descriptor(const uint8_t *data, size_t length,
    struct usb2_hub_descriptor *out)
{
	struct usb2_hub_descriptor hub = { 0 };
	unsigned bytes, i;

	if (!data || !out || length < HUB_FIXED_HEADER_SIZE)
		return USB2_INVALID;
	if (data[1] != HUB_DESCRIPTOR_TYPE || data[2] == 0)
		return USB2_TRANSFER;

	hub.ports = data[2];
	bytes = bitmap_bytes(hub.ports);
	/* Both variable-length fields must be present in a complete
	 * USB 2.0 hub descriptor. Keep the legacy power mask raw.
	 */
	if (bytes > USB2_HUB_BITMAP_BYTES ||
	    length != HUB_FIXED_HEADER_SIZE + 2U * bytes ||
	    data[0] != length)
		return USB2_TRANSFER;

	hub.characteristics = little16(data + 3);
	hub.power_on_delay_ms = (uint16_t)(2U * data[5]);
	hub.controller_current_ma = data[6];
	hub.bitmap_bytes = (uint8_t)bytes;
	for (i = 0; i < bytes; i++) {
		hub.device_removable[i] = data[HUB_FIXED_HEADER_SIZE + i];
		hub.power_control_mask[i] =
		    data[HUB_FIXED_HEADER_SIZE + bytes + i];
	}
	*out = hub;
	return USB2_OK;
}

enum usb2_result
usb2_hub_port_removable(const struct usb2_hub_descriptor *hub,
    unsigned port, int *out)
{
	if (!hub || !out || port == 0 || port > hub->ports ||
	    hub->bitmap_bytes != bitmap_bytes(hub->ports) ||
	    hub->bitmap_bytes > USB2_HUB_BITMAP_BYTES)
		return USB2_INVALID;

	/* The descriptor bit is set for a permanently attached device,
	 * not for a removable port.
	 */
	*out = !(hub->device_removable[port / 8] & (1U << (port % 8)));
	return USB2_OK;
}

enum usb2_result
usb2_decode_hub_port_status(const uint8_t *data, size_t length,
    struct usb2_hub_port_status *out)
{
	struct usb2_hub_port_status port = { 0 };
	uint16_t speed_flags;

	if (!data || !out || length != USB2_HUB_STATUS_SIZE)
		return USB2_INVALID;
	port.status = little16(data);
	port.change = little16(data + 2);
	port.connected = !!(port.status & HUB_PORT_CONNECTION);
	port.enabled = !!(port.status & HUB_PORT_ENABLE);
	port.suspended = !!(port.status & HUB_PORT_SUSPEND);
	port.overcurrent = !!(port.status & HUB_PORT_OVERCURRENT);
	port.resetting = !!(port.status & HUB_PORT_RESET);
	port.powered = !!(port.status & HUB_PORT_POWER);
	port.speed = USB2_SPEED_NONE;

	/* As in the original MINIX USB 2.0 hub path, speed describes
	 * a connected, enabled port. Other states are snapshots only;
	 * they do not prove a completed reset or downstream device.
	 */
	if (port.connected && port.enabled) {
		speed_flags = port.status &
		    (HUB_PORT_LOW_SPEED | HUB_PORT_HIGH_SPEED);
		switch (speed_flags) {
		case 0:
			port.speed = USB2_SPEED_FULL;
			break;
		case HUB_PORT_LOW_SPEED:
			port.speed = USB2_SPEED_LOW;
			break;
		case HUB_PORT_HIGH_SPEED:
			port.speed = USB2_SPEED_HIGH;
			break;
		default:
			return USB2_TRANSFER;
		}
	}
	*out = port;
	return USB2_OK;
}
