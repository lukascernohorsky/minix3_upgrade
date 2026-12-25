/*
 * External USB 2.0 hub metadata, independently implemented from the
 * standard wire layouts. No USB class request, polling or hardware I/O.
 */
#include "usb2.h"

#define HUB_DESCRIPTOR_TYPE 0x29U
#define HUB_FIXED_HEADER_SIZE 7U
#define USB_CLASS_HUB 9U
#define USB_ENDPOINT_INTERRUPT 3U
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

static int
valid_hub_metadata(const struct usb2_hub_descriptor *hub)
{
	return hub && hub->ports &&
	    hub->bitmap_bytes == bitmap_bytes(hub->ports) &&
	    hub->bitmap_bytes <= USB2_HUB_BITMAP_BYTES;
}

enum usb2_result
usb2_hub_port_removable(const struct usb2_hub_descriptor *hub,
    unsigned port, int *out)
{
	if (!valid_hub_metadata(hub) || !out || port == 0 ||
	    port > hub->ports)
		return USB2_INVALID;

	/* The descriptor bit is set for a permanently attached device,
	 * not for a removable port.
	 */
	*out = !(hub->device_removable[port / 8] & (1U << (port % 8)));
	return USB2_OK;
}

enum usb2_result
usb2_hub_port_inventory(const struct usb2_hub_descriptor *hub,
    struct usb2_hub_port_inventory *out)
{
	struct usb2_hub_port_inventory result = { 0 };
	unsigned port;
	int removable;
	enum usb2_result status;

	if (!valid_hub_metadata(hub) || !out)
		return USB2_INVALID;
	result.ports = hub->ports;
	for (port = 1; port <= hub->ports; port++) {
		status = usb2_hub_port_removable(hub, port, &removable);
		if (status != USB2_OK)
			return status;
		if (removable)
			result.removable_ports++;
		else
			result.nonremovable_ports++;
	}
	*out = result;
	return USB2_OK;
}

enum usb2_result
usb2_hub_status_inventory(const struct usb2_hub_descriptor *hub,
    const struct usb2_hub_port_observation *observations, size_t count,
    struct usb2_hub_status_inventory *out)
{
	struct usb2_hub_status_inventory result = { 0 };
	size_t i;

	if (!valid_hub_metadata(hub) || !observations || !out ||
	    count != hub->ports)
		return USB2_INVALID;
	result.ports = hub->ports;
	for (i = 0; i < count; i++) {
		const struct usb2_hub_port_status *s = &observations[i].status;
		if (!observations[i].available) {
			result.unavailable++;
			continue;
		}
		result.observed++;
		result.connected += !!s->connected;
		result.enabled += !!s->enabled;
		result.powered += !!s->powered;
		result.suspended += !!s->suspended;
		result.resetting += !!s->resetting;
		result.overcurrent += !!s->overcurrent;
		if (s->connected && s->enabled) {
			switch (s->speed) {
			case USB2_SPEED_LOW: result.low_speed++; break;
			case USB2_SPEED_FULL: result.full_speed++; break;
			case USB2_SPEED_HIGH: result.high_speed++; break;
			default: break;
			}
		}
	}
	*out = result;
	return USB2_OK;
}

enum usb2_result
usb2_hub_capabilities(const struct usb2_hub_descriptor *hub,
    struct usb2_hub_capabilities *out)
{
	struct usb2_hub_capabilities result = { 0 };
	uint16_t characteristics;

	if (!valid_hub_metadata(hub) || !out)
		return USB2_INVALID;
	characteristics = hub->characteristics;
	/* USB 2.0 hub descriptor: 00/01/1x encode the three modes. */
	switch (characteristics & 3U) {
	case 0: result.power_switching = USB2_HUB_POWER_GANGED; break;
	case 1: result.power_switching = USB2_HUB_POWER_INDIVIDUAL; break;
	default: result.power_switching = USB2_HUB_POWER_NONE; break;
	}
	switch ((characteristics >> 3) & 3U) {
	case 0: result.overcurrent_mode = USB2_HUB_OVERCURRENT_GLOBAL; break;
	case 1: result.overcurrent_mode = USB2_HUB_OVERCURRENT_INDIVIDUAL; break;
	default: result.overcurrent_mode = USB2_HUB_OVERCURRENT_NONE; break;
	}
	result.compound_device = !!(characteristics & 4U);
	result.port_indicators = !!(characteristics & 0x80U);
	*out = result;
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

enum usb2_result
usb2_hub_candidate(const struct usb2_device_descriptor *device,
    const struct usb2_hub_descriptor *hub, const uint8_t *configuration,
    size_t length, unsigned number, unsigned alternate,
    struct usb2_hub_candidate *out)
{
	struct usb2_hub_candidate candidate = { 0 };
	enum usb2_result result;

	if (!device || !valid_hub_metadata(hub) || !out)
		return USB2_INVALID;
	/* FS hub, HS single-TT and HS multiple-TT are the ordinary USB 2.0
	 * hub device protocols. Do not select or configure a TT here.
	 */
	if (device->device_class != USB_CLASS_HUB ||
	    device->device_subclass != 0 || device->device_protocol > 2)
		return USB2_UNSUPPORTED;

	result = usb2_find_interface(configuration, length, number, alternate,
	    &candidate.interface);
	if (result != USB2_OK)
		return result;
	if (candidate.interface.interface_class != USB_CLASS_HUB ||
	    candidate.interface.interface_subclass != 0 ||
	    candidate.interface.interface_protocol > 2 ||
	    candidate.interface.endpoints != 1)
		return USB2_UNSUPPORTED;

	result = usb2_find_endpoint(configuration, length, number, alternate,
	    0, &candidate.input);
	if (result != USB2_OK)
		return result;
	if ((candidate.input.attributes & 3U) != USB_ENDPOINT_INTERRUPT ||
	    !(candidate.input.address & 0x80U) ||
	    (candidate.input.address & 0x70U) ||
	    !(candidate.input.address & 15U) || !candidate.input.interval ||
	    (candidate.input.max_packet_size & 0x7ffU) < hub->bitmap_bytes)
		return USB2_UNSUPPORTED;

	candidate.device_protocol = device->device_protocol;
	candidate.notification_bytes = hub->bitmap_bytes;
	*out = candidate;
	return USB2_OK;
}

enum usb2_result
usb2_decode_hub_changes(const struct usb2_hub_descriptor *hub,
    const uint8_t *data, size_t length, struct usb2_hub_changes *out)
{
	struct usb2_hub_changes changes = { 0 };
	unsigned port;

	if (!valid_hub_metadata(hub) || !data || !out ||
	    length != hub->bitmap_bytes)
		return USB2_INVALID;

	changes.ports = hub->ports;
	changes.hub_pending = !!(data[0] & 1U);
	/* Port numbers are one-based; ignore trailing padding bits that
	 * do not represent a declared port. Bit zero is kept separately.
	 * A notification is only a reason to inspect a status later.
	 */
	for (port = 1; port <= hub->ports; port++) {
		uint8_t mask = (uint8_t)(1U << (port % 8));
		if (data[port / 8] & mask) {
			changes.changed[port / 8] |= mask;
			changes.pending_ports++;
		}
	}
	*out = changes;
	return USB2_OK;
}

enum usb2_result
usb2_hub_port_pending(const struct usb2_hub_changes *changes,
    unsigned port, int *out)
{
	if (!changes || !out || port == 0 || port > changes->ports)
		return USB2_INVALID;
	*out = !!(changes->changed[port / 8] & (1U << (port % 8)));
	return USB2_OK;
}
