/* Standard USB device descriptor decoding, independent of hardware. */
#include <assert.h>
#include <stdio.h>
#include "usb2.h"

int main(void)
{
	uint8_t data[USB2_DEVICE_DESCRIPTOR_SIZE] = {
		18, 1, 0x00, 0x02, 0x00, 0x00, 0x00, 64,
		0x34, 0x12, 0x78, 0x56, 0x01, 0x01, 1, 2, 3, 1
	};
	struct usb2_device_descriptor desc = { 0 };
	const uint8_t full_sizes[] = {8, 16, 32, 64};
	uint8_t qualifier[] = {10, 6, 0, 2, 0, 0, 0, 64, 2, 0};
	struct usb2_device_qualifier other = { 0 };
	unsigned i;

	assert(usb2_decode_device(data, sizeof(data), USB2_SPEED_HIGH,
	    &desc) == USB2_OK);
	assert(desc.usb_version == 0x0200 && desc.device_version == 0x0101);
	assert(desc.vendor == 0x1234 && desc.product == 0x5678);
	assert(desc.max_packet0 == 64 && desc.configurations == 1);
	assert(desc.manufacturer == 1 && desc.product_string == 2 &&
	    desc.serial_number == 3);
	assert(desc.device_class == 0 && desc.device_subclass == 0 &&
	    desc.device_protocol == 0);
	/* Full and low-speed descriptors use the same wire format but
	 * their default endpoint packet sizes are distinct. */
	for (i = 0; i < sizeof(full_sizes); i++) {
		data[7] = full_sizes[i];
		assert(usb2_decode_device(data, sizeof(data), USB2_SPEED_FULL,
		    &desc) == USB2_OK);
		assert(desc.max_packet0 == full_sizes[i]);
	}
	data[4] = 3;
	data[5] = 1;
	data[6] = 1;
	data[14] = 0;
	data[15] = 0;
	data[16] = 0;
	data[7] = 8;
	assert(usb2_decode_device(data, sizeof(data), USB2_SPEED_LOW,
	    &desc) == USB2_OK);
	assert(desc.device_class == 3 && desc.device_protocol == 1 &&
	    desc.max_packet0 == 8);
	assert(desc.manufacturer == 0 && desc.product_string == 0 &&
	    desc.serial_number == 0);
	/* Incomplete input should not publish partial metadata. */
	assert(usb2_decode_device(data, 8, USB2_SPEED_LOW, &desc) ==
	    USB2_INVALID);
	assert(desc.vendor == 0x1234 && desc.max_packet0 == 8);
	assert(desc.manufacturer == 0 && desc.product_string == 0 &&
	    desc.serial_number == 0);
	/* A dual-speed device at full speed advertises its high-speed
	 * configuration count and control endpoint packet size.
	 */
	assert(usb2_decode_device_qualifier(qualifier, sizeof(qualifier),
	    USB2_SPEED_FULL, &other) == USB2_OK);
	assert(other.other_speed == USB2_SPEED_HIGH &&
	    other.usb_version == 0x0200 && other.max_packet0 == 64 &&
	    other.configurations == 2);
	qualifier[7] = 32;
	qualifier[8] = 1;
	assert(usb2_decode_device_qualifier(qualifier, sizeof(qualifier),
	    USB2_SPEED_HIGH, &other) == USB2_OK);
	assert(other.other_speed == USB2_SPEED_FULL &&
	    other.max_packet0 == 32 && other.configurations == 1);
	assert(usb2_decode_device_qualifier(qualifier, sizeof(qualifier),
	    USB2_SPEED_LOW, &other) == USB2_UNSUPPORTED);
	assert(other.other_speed == USB2_SPEED_FULL);
	puts("USB2 standard device descriptor decode passed");
	return 0;
}
