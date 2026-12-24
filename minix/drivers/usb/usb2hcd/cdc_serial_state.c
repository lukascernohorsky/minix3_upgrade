/* Standard CDC serial-state notification metadata; no I/O or delivery. */
#include "usb2.h"

static uint16_t
le16(const uint8_t *p)
{
	return (uint16_t)(p[0] | ((uint16_t)p[1] << 8));
}

enum usb2_result
usb2_decode_cdc_serial_state(const uint8_t *data, size_t length,
    unsigned interface, struct usb2_cdc_serial_state *out)
{
	struct usb2_cdc_serial_state state = { 0 };

	if (!data || !out || interface > UINT8_MAX ||
	    length != USB2_CDC_SERIAL_STATE_SIZE)
		return USB2_INVALID;
	/* Interface-specific notification header, SERIAL_STATE, wValue 0,
	 * matching communication interface and exactly two status bytes.
	 */
	if (data[0] != 0xa1U || data[1] != 0x20U ||
	    le16(data + 2) != 0 || le16(data + 4) != interface ||
	    le16(data + 6) != 2)
		return USB2_TRANSFER;

	state.interface = (uint8_t)interface;
	state.bitmap = le16(data + 8);
	state.dcd = (state.bitmap & 0x01U) != 0;
	state.dsr = (state.bitmap & 0x02U) != 0;
	state.break_detected = (state.bitmap & 0x04U) != 0;
	state.ring = (state.bitmap & 0x08U) != 0;
	state.framing_error = (state.bitmap & 0x10U) != 0;
	state.parity_error = (state.bitmap & 0x20U) != 0;
	state.overrun = (state.bitmap & 0x40U) != 0;
	*out = state;
	return USB2_OK;
}
