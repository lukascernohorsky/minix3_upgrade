/*
 * Common PS/2 relative mouse framing and i8042 byte classification.
 * No controller access, IPC or architecture-specific assumptions.
 */
#include "pckbd.h"
#include "ps2_mouse.h"

#define PS2_BUTTONS 0x07U
#define PS2_SYNC 0x08U
#define PS2_X_SIGN 0x10U
#define PS2_Y_SIGN 0x20U
#define PS2_X_OVERFLOW 0x40U
#define PS2_Y_OVERFLOW 0x80U

enum pckbd_byte_kind
pckbd_classify_byte(uint8_t status, uint8_t byte, bool waiting_keyboard_ack)
{
	if (!(status & KB_OUT_FULL))
		return PCKBD_BYTE_EMPTY;
	if (status & (KB_TIMEOUT | KB_PARITY))
		return (status & KB_AUX_BYTE) ? PCKBD_BYTE_BAD_AUX :
		    PCKBD_BYTE_BAD_KEYBOARD;
	/* A mouse packet may contain 0xfa anywhere, including in its motion
	 * bytes. Only the keyboard port may acknowledge or request retransmission. */
	if (status & KB_AUX_BYTE)
		return PCKBD_BYTE_AUX;
	if (waiting_keyboard_ack && byte == KB_ACK)
		return PCKBD_BYTE_KEYBOARD_ACK;
	if (waiting_keyboard_ack && byte == KB_RESEND)
		return PCKBD_BYTE_KEYBOARD_RESEND;
	return PCKBD_BYTE_KEYBOARD;
}

void
ps2_mouse_discard_partial(struct ps2_mouse_state *state)
{
	state->used = 0;
}

static int16_t
decode_axis(uint8_t header, uint8_t byte, unsigned sign, unsigned overflow)
{
	if (header & overflow)
		return 0;
	/* The sign is the ninth bit, independent of the lower byte's bit 7.
	 * In particular, 0x00 with sign set is -256, not zero. */
	return (int16_t)((int)byte - ((header & sign) ? 256 : 0));
}

bool
ps2_mouse_feed(struct ps2_mouse_state *state, uint8_t byte,
    struct ps2_mouse_sample *sample)
{
	struct ps2_mouse_sample value;
	uint8_t header;

	if (state->used == 0 && !(byte & PS2_SYNC))
		return false;
	state->bytes[state->used++] = byte;
	if (state->used < sizeof(state->bytes))
		return false;
	state->used = 0;

	header = state->bytes[0];
	value.buttons = header & PS2_BUTTONS;
	value.changed = state->buttons ^ value.buttons;
	value.dx = decode_axis(header, state->bytes[1],
	    PS2_X_SIGN, PS2_X_OVERFLOW);
	value.dy = decode_axis(header, state->bytes[2],
	    PS2_Y_SIGN, PS2_Y_OVERFLOW);
	state->buttons = value.buttons;
	*sample = value;
	return true;
}
