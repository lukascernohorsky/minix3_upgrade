/* Standard configuration metadata with ordinary USB device profiles. */
#include <assert.h>
#include <stdio.h>
#include "usb2.h"

int main(void)
{
	/* A self-powered composite HID + USB mass-storage configuration.
	 * The HID class descriptor is opaque to this standard parser.
	 */
	const uint8_t composite[] = {
		9, 2, 57, 0, 2, 1, 4, 0xc0, 25,
		9, 4, 0, 0, 1, 3, 0, 0, 0,
		9, 0x21, 0x11, 0x01, 0, 1, 0x22, 32, 0,
		7, 5, 0x81, 3, 8, 0, 10,
		9, 4, 1, 0, 2, 8, 6, 0x50, 0,
		7, 5, 0x82, 2, 64, 0, 0,
		7, 5, 0x03, 2, 64, 0, 0
	};
	/* Streaming-style alternate setting: default idle, alt 1 active. */
	const uint8_t alternate[] = {
		9, 2, 36, 0, 1, 2, 0, 0x80, 50,
		9, 4, 0, 0, 0, 1, 2, 0, 0,
		9, 4, 0, 1, 1, 1, 2, 0, 0,
		9, 5, 0x81, 1, 64, 0, 1, 0, 0
	};
	struct usb2_configuration_descriptor header = { 0 };
	struct usb2_configuration_summary summary = { { 0 }, 0, 0 };

	assert(sizeof(composite) == 57 && sizeof(alternate) == 36);
	assert(usb2_decode_configuration_header(composite, 9, &header) ==
	    USB2_OK);
	assert(header.total_length == sizeof(composite));
	assert(header.interfaces == 2 && header.configuration_value == 1);
	assert(header.configuration_string == 4 && header.attributes == 0xc0);
	assert(header.max_power_ma == 50);
	assert(usb2_decode_configuration(composite, sizeof(composite),
	    &summary) == USB2_OK);
	assert(summary.header.total_length == header.total_length);
	assert(summary.header.interfaces == 2 &&
	    summary.interface_descriptors == 2 &&
	    summary.endpoint_descriptors == 3);

	assert(usb2_decode_configuration(alternate, sizeof(alternate),
	    &summary) == USB2_OK);
	assert(summary.header.interfaces == 1 &&
	    summary.header.configuration_value == 2 &&
	    summary.header.max_power_ma == 100);
	assert(summary.interface_descriptors == 2 &&
	    summary.endpoint_descriptors == 1);

	/* Initial header read alone is valid for planning a second read,
	 * not for publishing a complete configuration summary. */
	assert(usb2_decode_configuration(composite, 9, &summary) ==
	    USB2_TRANSFER);
	assert(summary.header.configuration_value == 2 &&
	    summary.endpoint_descriptors == 1);
	puts("USB2 configuration header and composite/alternate metadata passed");
	return 0;
}
