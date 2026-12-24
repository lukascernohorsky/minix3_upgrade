/* Ordinary CPU-only CDC Ethernet state snapshots. */
#include <assert.h>
#include <stdio.h>
#include "usb2.h"

int
main(void)
{
	const uint8_t connected[] = {0xa1, 0, 1, 0, 2, 0, 0, 0};
	const uint8_t disconnected[] = {0xa1, 0, 0, 0, 2, 0, 0, 0};
	const uint8_t speed[] = {0xa1, 0x2a, 0, 0, 2, 0, 8, 0,
	    0x00, 0xe1, 0xf5, 0x05, 0x80, 0x96, 0x98, 0x00};
	const uint8_t symmetric[] = {0xa1, 0x2a, 0, 0, 3, 0, 8, 0,
	    0x80, 0x96, 0x98, 0x00, 0x80, 0x96, 0x98, 0x00};
	const uint8_t zero[] = {0xa1, 0x2a, 0, 0, 3, 0, 8, 0,
	    0, 0, 0, 0, 0, 0, 0, 0};
	struct usb2_cdc_network_state state = { 0 };

	assert(usb2_decode_cdc_network_state(connected, sizeof(connected), 2,
	    &state) == USB2_OK);
	assert(state.kind == USB2_CDC_NETWORK_CONNECTION && state.interface == 2 &&
	    state.connected && !state.downstream_bps && !state.upstream_bps);
	assert(usb2_decode_cdc_network_state(speed, sizeof(speed), 2,
	    &state) == USB2_OK);
	assert(state.kind == USB2_CDC_NETWORK_SPEED && state.interface == 2 &&
	    state.downstream_bps == 100000000U && state.upstream_bps == 10000000U);
	assert(usb2_decode_cdc_network_state(disconnected, sizeof(disconnected), 2,
	    &state) == USB2_OK);
	assert(state.kind == USB2_CDC_NETWORK_CONNECTION && !state.connected &&
	    !state.downstream_bps && !state.upstream_bps);
	assert(usb2_decode_cdc_network_state(symmetric, sizeof(symmetric), 3,
	    &state) == USB2_OK && state.downstream_bps == 10000000U &&
	    state.upstream_bps == 10000000U);
	/* A report for another communication interface is not its state. */
	assert(usb2_decode_cdc_network_state(speed, sizeof(speed), 3,
	    &state) == USB2_TRANSFER && state.interface == 3 &&
	    state.upstream_bps == 10000000U);
	assert(usb2_decode_cdc_network_state(zero, sizeof(zero), 3,
	    &state) == USB2_OK && state.kind == USB2_CDC_NETWORK_SPEED &&
	    !state.downstream_bps && !state.upstream_bps);
	puts("USB2 CDC normal network connection and speed metadata passed");
	return 0;
}
