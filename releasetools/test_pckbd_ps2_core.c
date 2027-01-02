#include <assert.h>
#include <stdio.h>
#include "pckbd.h"
#include "ps2_mouse.h"

static struct ps2_mouse_sample
feed_packet(struct ps2_mouse_state *state, uint8_t h, uint8_t x, uint8_t y)
{
	struct ps2_mouse_sample s = { 0xff, 0xff, 777, 777 };

	assert(!ps2_mouse_feed(state, h, &s));
	assert(s.buttons == 0xff && s.changed == 0xff && s.dx == 777 && s.dy == 777);
	assert(!ps2_mouse_feed(state, x, &s));
	assert(s.buttons == 0xff && s.changed == 0xff && s.dx == 777 && s.dy == 777);
	assert(ps2_mouse_feed(state, y, &s));
	return s;
}

int
main(void)
{
	struct ps2_mouse_state state = { {0, 0, 0}, 0, 0 };
	struct ps2_mouse_sample s = { 0xff, 0xff, 777, 777 };
	unsigned status, ack, b, prior, next, over;
	int delta;
	enum pckbd_byte_kind wanted;

	for (status = 0; status < 256; status++)
		for (ack = 0; ack < 2; ack++)
			for (b = 0; b < 256; b++) {
				/* Exhaustively test independent source/error/ACK
				 * decisions, including unrelated status bits. */
				if (!(status & 1))
					wanted = PCKBD_BYTE_EMPTY;
				else if (status & 0x20)
					wanted = (status & 0xc0) ?
					    PCKBD_BYTE_BAD_AUX : PCKBD_BYTE_AUX;
				else if (status & 0xc0)
					wanted = PCKBD_BYTE_BAD_KEYBOARD;
				else if (ack && b == 0xfa)
					wanted = PCKBD_BYTE_KEYBOARD_ACK;
				else if (ack && b == 0xfe)
					wanted = PCKBD_BYTE_KEYBOARD_RESEND;
				else
					wanted = PCKBD_BYTE_KEYBOARD;
				assert(pckbd_classify_byte(status, b, ack) == wanted);
			}
	puts("PASS: all 131072 i8042 status/data/ACK combinations");

	for (delta = -256; delta <= 255; delta++) {
		uint8_t sx = (delta < 0) ? 0x10 : 0;
		uint8_t sy = (delta < 0) ? 0x20 : 0;
		for (over = 0; over < 4; over++) {
			s = feed_packet(&state, 8 | sx | sy | (over << 6),
			    (uint8_t)delta, (uint8_t)delta);
			assert(s.dx == ((over & 1) ? 0 : delta));
			assert(s.dy == ((over & 2) ? 0 : delta));
			assert(s.buttons == 0 && s.changed == 0);
		}
	}
	puts("PASS: all 512 signed ninth-bit values, independent per-axis overflow");

	for (prior = 0; prior < 8; prior++)
		for (next = 0; next < 8; next++) {
			s = feed_packet(&state, 8 | prior, 0, 0);
			assert(s.buttons == prior);
			s = feed_packet(&state, 8 | next | 0xc0, 0xff, 0xff);
			assert(s.buttons == next && s.changed == (prior ^ next));
			assert(s.dx == 0 && s.dy == 0);
		}
	puts("PASS: all 64 button transitions, including overflowed packets");

	s = feed_packet(&state, 9, 0, 0);
	assert(s.buttons == 1);
	assert(!ps2_mouse_feed(&state, 0x01, &s));
	assert(!ps2_mouse_feed(&state, 0x00, &s));
	assert(!ps2_mouse_feed(&state, 0x09, &s));
	assert(!ps2_mouse_feed(&state, 0xfa, &s));
	ps2_mouse_discard_partial(&state);
	assert(state.buttons == 1);
	assert(!ps2_mouse_feed(&state, 0x01, &s));
	s = feed_packet(&state, 0x08, 0xfa, 0x08);
	assert(s.buttons == 0 && s.changed == 1 && s.dx == 250 && s.dy == 8);
	puts("PASS: synchronization, partial discard, unchanged output and data bytes 0xfa/0x08");

	return 0;
}
