/* Native USB 2.0 standard device descriptor decoding; no I/O. */
#include "usb2.h"

static uint16_t
le16(const volatile uint8_t *p)
{
	return (uint16_t)(p[0] | ((uint16_t)p[1] << 8));
}

enum usb2_result
usb2_decode_device(const volatile uint8_t *data, size_t length,
    enum usb2_speed speed, struct usb2_device_descriptor *out)
{
	struct usb2_device_descriptor desc = { 0 };
	uint8_t max_packet;

	if (!data || !out || length != USB2_DEVICE_DESCRIPTOR_SIZE)
		return USB2_INVALID;
	if (data[0] != USB2_DEVICE_DESCRIPTOR_SIZE || data[1] != 1 ||
	    data[17] == 0)
		return USB2_TRANSFER;

	max_packet = data[7];
	switch (speed) {
	case USB2_SPEED_LOW:
		if (max_packet != 8)
			return USB2_TRANSFER;
		break;
	case USB2_SPEED_FULL:
		if (max_packet != 8 && max_packet != 16 &&
		    max_packet != 32 && max_packet != 64)
			return USB2_TRANSFER;
		break;
	case USB2_SPEED_HIGH:
		if (max_packet != 64)
			return USB2_TRANSFER;
		break;
	default:
		return USB2_INVALID;
	}

	desc.usb_version = le16(data + 2);
	desc.device_class = data[4];
	desc.device_subclass = data[5];
	desc.device_protocol = data[6];
	desc.max_packet0 = max_packet;
	desc.vendor = le16(data + 8);
	desc.product = le16(data + 10);
	desc.device_version = le16(data + 12);
	desc.manufacturer = data[14];
	desc.product_string = data[15];
	desc.serial_number = data[16];
	desc.configurations = data[17];
	*out = desc;
	return USB2_OK;
}
