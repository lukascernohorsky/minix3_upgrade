/* Native USB 2.0 standard device descriptor decoding; no I/O. */
#include "usb2.h"

static uint16_t
le16(const volatile uint8_t *p)
{
	return (uint16_t)(p[0] | ((uint16_t)p[1] << 8));
}

static int
packet0_valid(uint8_t size, enum usb2_speed speed)
{
	switch (speed) {
	case USB2_SPEED_LOW:
		return size == 8;
	case USB2_SPEED_FULL:
		return size == 8 || size == 16 || size == 32 || size == 64;
	case USB2_SPEED_HIGH:
		return size == 64;
	default:
		return 0;
	}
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
	if (!packet0_valid(max_packet, speed))
		return (speed == USB2_SPEED_LOW || speed == USB2_SPEED_FULL ||
		    speed == USB2_SPEED_HIGH) ? USB2_TRANSFER : USB2_INVALID;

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

/* USB 2.0 qualifier advertises the counterpart of the current speed. */
enum usb2_result
usb2_decode_device_qualifier(const uint8_t *data, size_t length,
    enum usb2_speed current_speed, struct usb2_device_qualifier *out)
{
	struct usb2_device_qualifier desc = { 0 };

	if (!data || !out || length != USB2_DEVICE_QUALIFIER_SIZE)
		return USB2_INVALID;
	switch (current_speed) {
	case USB2_SPEED_FULL:
		desc.other_speed = USB2_SPEED_HIGH;
		break;
	case USB2_SPEED_HIGH:
		desc.other_speed = USB2_SPEED_FULL;
		break;
	case USB2_SPEED_LOW:
		return USB2_UNSUPPORTED;
	default:
		return USB2_INVALID;
	}
	if (data[0] != USB2_DEVICE_QUALIFIER_SIZE || data[1] != 6 ||
	    data[8] == 0 || data[9] != 0 ||
	    !packet0_valid(data[7], desc.other_speed))
		return USB2_TRANSFER;

	desc.usb_version = le16(data + 2);
	desc.device_class = data[4];
	desc.device_subclass = data[5];
	desc.device_protocol = data[6];
	desc.max_packet0 = data[7];
	desc.configurations = data[8];
	*out = desc;
	return USB2_OK;
}
