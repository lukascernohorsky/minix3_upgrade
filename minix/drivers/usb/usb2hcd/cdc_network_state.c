/* Ordinary CDC Ethernet notification metadata; no I/O or delivery. */
#include "usb2.h"

static uint16_t
le16(const uint8_t *p)
{
	return (uint16_t)(p[0] | ((uint16_t)p[1] << 8));
}

static uint32_t
le32(const uint8_t *p)
{
	return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
	    ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

enum usb2_result
usb2_decode_cdc_network_state(const uint8_t *data, size_t length,
    unsigned interface, struct usb2_cdc_network_state *out)
{
	struct usb2_cdc_network_state state = { 0 };

	if (!data || !out || interface > UINT8_MAX ||
	    (length != 8 && length != 16))
		return USB2_INVALID;
	if (data[0] != 0xa1U || le16(data + 4) != interface)
		return USB2_TRANSFER;
	state.interface = (uint8_t)interface;
	switch (data[1]) {
	case 0x00: /* NETWORK_CONNECTION */
		if (length != 8 || le16(data + 2) > 1 || le16(data + 6) != 0)
			return USB2_TRANSFER;
		state.kind = USB2_CDC_NETWORK_CONNECTION;
		state.connected = (uint8_t)le16(data + 2);
		break;
	case 0x2a: /* CONNECTION_SPEED_CHANGE */
		if (length != 16 || le16(data + 2) != 0 || le16(data + 6) != 8)
			return USB2_TRANSFER;
		state.kind = USB2_CDC_NETWORK_SPEED;
		state.downstream_bps = le32(data + 8);
		state.upstream_bps = le32(data + 12);
		break;
	default:
		return USB2_TRANSFER;
	}
	*out = state;
	return USB2_OK;
}
