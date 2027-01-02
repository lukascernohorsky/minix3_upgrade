#ifndef _DRIVERS_PS2_MOUSE_H
#define _DRIVERS_PS2_MOUSE_H

#include <stdbool.h>
#include <stdint.h>

/* Standard three-byte relative PS/2 mouse protocol. Zero initialization
 * starts between packets with all buttons released. */
struct ps2_mouse_state {
	uint8_t bytes[3];
	uint8_t used;
	uint8_t buttons;
};

struct ps2_mouse_sample {
	uint8_t buttons;
	uint8_t changed;
	int16_t dx;
	int16_t dy;
};

enum pckbd_byte_kind {
	PCKBD_BYTE_EMPTY,
	PCKBD_BYTE_BAD_KEYBOARD,
	PCKBD_BYTE_BAD_AUX,
	PCKBD_BYTE_KEYBOARD_ACK,
	PCKBD_BYTE_KEYBOARD_RESEND,
	PCKBD_BYTE_KEYBOARD,
	PCKBD_BYTE_AUX
};

/* Interpret one sampled i8042 status/data pair without touching the bus. */
enum pckbd_byte_kind pckbd_classify_byte(uint8_t status, uint8_t byte,
    bool waiting_keyboard_ack);

/* Drop a partial frame without forgetting the last reported button state. */
void ps2_mouse_discard_partial(struct ps2_mouse_state *state);

/* Return true for a complete packet; leave sample untouched otherwise.
 * Each overflowed axis produces no relative movement; the other axis and
 * button flags remain usable. */
bool ps2_mouse_feed(struct ps2_mouse_state *state, uint8_t byte,
    struct ps2_mouse_sample *sample);

#endif /* !_DRIVERS_PS2_MOUSE_H */
