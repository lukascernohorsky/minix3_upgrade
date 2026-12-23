/* Ordinary external USB 2.0 hub descriptor and port status fixtures. */
#include <assert.h>
#include <stdio.h>
#include "usb2.h"

int main(void)
{
	const uint8_t hub4[] = {
		9, 0x29, 4, 0x09, 0, 50, 100, 0x02, 0xff
	};
	/* Eight ports include port 8 in a second bitmap byte. */
	const uint8_t hub8[] = {
		11, 0x29, 8, 0x02, 0, 25, 50,
		0x00, 0x01, 0xff, 0xff
	};
	const uint8_t high[] = { 0x03, 0x05, 0x01, 0 };
	const uint8_t full[] = { 0x03, 0x01, 0, 0 };
	const uint8_t low[] = { 0x03, 0x03, 0, 0 };
	const uint8_t reset[] = { 0x11, 0x01, 0, 0 };
	const uint8_t detached[] = { 0, 0x01, 0x01, 0 };
	const uint8_t suspended[] = { 0x07, 0x01, 0x04, 0 };
	struct usb2_hub_descriptor hub = { 0 };
	struct usb2_hub_port_status port = { 0 };
	int removable = 0;

	assert(usb2_decode_hub_descriptor(hub4, sizeof(hub4), &hub) ==
	    USB2_OK);
	assert(hub.ports == 4 && hub.characteristics == 9 &&
	    hub.power_on_delay_ms == 100 && hub.controller_current_ma == 100);
	assert(hub.bitmap_bytes == 1 && hub.power_control_mask[0] == 0xff);
	assert(usb2_hub_port_removable(&hub, 1, &removable) == USB2_OK &&
	    removable == 0);
	assert(usb2_hub_port_removable(&hub, 4, &removable) == USB2_OK &&
	    removable == 1);

	assert(usb2_decode_hub_descriptor(hub8, sizeof(hub8), &hub) ==
	    USB2_OK);
	assert(hub.ports == 8 && hub.bitmap_bytes == 2 &&
	    hub.power_on_delay_ms == 50 && hub.controller_current_ma == 50);
	assert(usb2_hub_port_removable(&hub, 7, &removable) == USB2_OK &&
	    removable == 1);
	assert(usb2_hub_port_removable(&hub, 8, &removable) == USB2_OK &&
	    removable == 0);

	assert(usb2_decode_hub_port_status(high, sizeof(high), &port) ==
	    USB2_OK);
	assert(port.connected && port.enabled && port.powered &&
	    port.speed == USB2_SPEED_HIGH && port.change == 1);
	assert(usb2_decode_hub_port_status(full, sizeof(full), &port) ==
	    USB2_OK && port.speed == USB2_SPEED_FULL);
	assert(usb2_decode_hub_port_status(low, sizeof(low), &port) ==
	    USB2_OK && port.speed == USB2_SPEED_LOW);
	assert(usb2_decode_hub_port_status(reset, sizeof(reset), &port) ==
	    USB2_OK);
	assert(port.resetting && port.connected && !port.enabled &&
	    port.speed == USB2_SPEED_NONE);
	assert(usb2_decode_hub_port_status(suspended, sizeof(suspended),
	    &port) == USB2_OK);
	assert(port.suspended && port.speed == USB2_SPEED_FULL &&
	    port.change == 4);
	assert(usb2_decode_hub_port_status(detached, sizeof(detached),
	    &port) == USB2_OK);
	assert(!port.connected && !port.enabled && port.powered &&
	    port.speed == USB2_SPEED_NONE && port.change == 1);
	puts("USB2 external hub descriptor and port status metadata passed");
	return 0;
}
