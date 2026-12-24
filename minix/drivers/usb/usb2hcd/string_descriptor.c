/* Standard USB string descriptors, interpreted only as CPU-owned metadata. */
#include "usb2.h"

static uint16_t
le16(const uint8_t *p)
{
	return (uint16_t)(p[0] | ((uint16_t)p[1] << 8));
}

static int
complete_string(const uint8_t *data, size_t length)
{
	return length >= 2 && length <= 2 + USB2_STRING_MAX_UNITS * 2 &&
	    length % 2 == 0 && data[0] == length && data[1] == 3;
}

static int
hex_value(uint16_t c)
{
	if (c >= '0' && c <= '9') return c - '0';
	if (c >= 'A' && c <= 'F') return c - 'A' + 10;
	if (c >= 'a' && c <= 'f') return c - 'a' + 10;
	return -1;
}

enum usb2_result
usb2_decode_cdc_mac_string(const uint8_t *data, size_t length,
    struct usb2_cdc_mac_metadata *out)
{
	struct usb2_cdc_mac_metadata mac = { 0 };
	size_t i;
	int hi, lo;

	if (!data || !out) return USB2_INVALID;
	if (length != 26 || !complete_string(data, length)) return USB2_TRANSFER;
	for (i = 0; i < USB2_CDC_MAC_ADDRESS_SIZE; i++) {
		hi = hex_value(le16(data + 2 + 4*i));
		lo = hex_value(le16(data + 4 + 4*i));
		if (hi < 0 || lo < 0) return USB2_TRANSFER;
		mac.octets[i] = (uint8_t)((hi << 4) | lo);
	}
	*out = mac;
	return USB2_OK;
}

enum usb2_result
usb2_decode_string_languages(const uint8_t *data, size_t length,
    struct usb2_string_languages *out)
{
	struct usb2_string_languages list = { 0 };
	size_t i;

	if (!data || !out)
		return USB2_INVALID;
	if (!complete_string(data, length) || length < 4)
		return USB2_TRANSFER;

	list.count = (length - 2) / 2;
	for (i = 0; i < list.count; i++) {
		list.language[i] = le16(data + 2 + 2 * i);
		if (list.language[i] == 0)
			return USB2_TRANSFER;
	}
	*out = list;
	return USB2_OK;
}

enum usb2_result
usb2_decode_string_text(const uint8_t *data, size_t length,
    struct usb2_string_text *out)
{
	struct usb2_string_text text = { 0 };
	size_t offset;
	uint32_t value, low;

	if (!data || !out)
		return USB2_INVALID;
	if (!complete_string(data, length))
		return USB2_TRANSFER;

	for (offset = 2; offset < length; offset += 2) {
		value = le16(data + offset);
		if (value >= 0xd800U && value <= 0xdbffU) {
			if (length - offset < 4)
				return USB2_TRANSFER;
			low = le16(data + offset + 2);
			if (low < 0xdc00U || low > 0xdfffU)
				return USB2_TRANSFER;
			value = 0x10000U + ((value - 0xd800U) << 10) +
			    (low - 0xdc00U);
			offset += 2;
		} else if (value >= 0xdc00U && value <= 0xdfffU)
			return USB2_TRANSFER;
		text.codepoint[text.count++] = value;
	}
	*out = text;
	return USB2_OK;
}
