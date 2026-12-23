/* Normal CPU-only CDC serial state snapshots; no device operations. */
#include <assert.h>
#include <stdio.h>
#include "usb2.h"

int
main(void)
{
	const uint8_t connected[] = {0xa1, 0x20, 0, 0, 2, 0, 2, 0, 3, 0};
	const uint8_t idle[] = {0xa1, 0x20, 0, 0, 2, 0, 2, 0, 0, 0};
	const uint8_t diagnostic[] = {0xa1, 0x20, 0, 0, 2, 0, 2, 0, 0x70, 0};
	const uint8_t line[] = {0xa1, 0x20, 0, 0, 0, 0, 2, 0, 0x0c, 0};
	struct usb2_cdc_serial_state state = { 0 };

	assert(usb2_decode_cdc_serial_state(connected, sizeof(connected), 2,
	    &state) == USB2_OK);
	assert(state.interface == 2 && state.bitmap == 3 && state.dcd &&
	    state.dsr && !state.break_detected && !state.ring &&
	    !state.framing_error && !state.parity_error && !state.overrun);
	assert(usb2_decode_cdc_serial_state(idle, sizeof(idle), 2, &state) ==
	    USB2_OK && state.bitmap == 0 && !state.dcd && !state.dsr);
	assert(usb2_decode_cdc_serial_state(diagnostic, sizeof(diagnostic), 2,
	    &state) == USB2_OK && state.bitmap == 0x70 &&
	    state.framing_error && state.parity_error && state.overrun);
	assert(usb2_decode_cdc_serial_state(line, sizeof(line), 0, &state) ==
	    USB2_OK && state.interface == 0 && state.break_detected &&
	    state.ring && !state.framing_error && !state.parity_error &&
	    !state.overrun);
	/* A report belonging to another interface is not its current state. */
	assert(usb2_decode_cdc_serial_state(line, sizeof(line), 2, &state) ==
	    USB2_TRANSFER);
	assert(state.interface == 0 && state.bitmap == 0x0c);
	puts("USB2 CDC normal serial-state metadata passed");
	return 0;
}
