/* Standard CDC line-coding metadata; CPU-owned bytes only, no I/O. */
#include "usb2.h"

enum usb2_result
usb2_decode_cdc_line_coding(const uint8_t *data, size_t length,
    struct usb2_cdc_line_coding *out)
{
	struct usb2_cdc_line_coding coding = { 0 };

	if (!data || !out || length != USB2_CDC_LINE_CODING_SIZE)
		return USB2_INVALID;
	/* Normalized stop bits in half-bit units. */
	if (data[4] > 2 || data[5] > USB2_CDC_PARITY_SPACE)
		return USB2_TRANSFER;
	/* Standard data widths; individual devices may support a subset. */
	if ((data[6] < 5 || data[6] > 8) && data[6] != 16)
		return USB2_TRANSFER;

	coding.baud = (uint32_t)data[0] | ((uint32_t)data[1] << 8) |
	    ((uint32_t)data[2] << 16) | ((uint32_t)data[3] << 24);
	coding.stop_half_bits = (uint8_t)(2U + data[4]);
	coding.parity = data[5];
	coding.data_bits = data[6];
	*out = coding;
	return USB2_OK;
}
