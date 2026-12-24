/* Ordinary serial line metadata snapshots, without a device or transport. */
#include <assert.h>
#include <stdio.h>
#include "usb2.h"

int
main(void)
{
	const uint8_t standard[] = {0x80, 0x25, 0, 0, 0, 0, 8};
	const uint8_t even_two[] = {0x00, 0xc2, 0x01, 0, 2, 2, 7};
	const uint8_t odd_half[] = {0xb0, 0x04, 0, 0, 1, 1, 5};
	const uint8_t mark_six[] = {0x00, 0x4b, 0, 0, 0, 3, 6};
	const uint8_t space_sixteen[] = {0xc0, 0xc6, 0x2d, 0, 0, 4, 16};
	struct usb2_cdc_line_coding coding = { 0 };

	assert(usb2_decode_cdc_line_coding(standard, sizeof(standard),
	    &coding) == USB2_OK);
	assert(coding.baud == 9600 && coding.stop_half_bits == 2 &&
	    coding.parity == USB2_CDC_PARITY_NONE && coding.data_bits == 8);
	assert(usb2_decode_cdc_line_coding(even_two, sizeof(even_two),
	    &coding) == USB2_OK);
	assert(coding.baud == 115200 && coding.stop_half_bits == 4 &&
	    coding.parity == USB2_CDC_PARITY_EVEN && coding.data_bits == 7);
	assert(usb2_decode_cdc_line_coding(odd_half, sizeof(odd_half),
	    &coding) == USB2_OK);
	assert(coding.baud == 1200 && coding.stop_half_bits == 3 &&
	    coding.parity == USB2_CDC_PARITY_ODD && coding.data_bits == 5);
	assert(usb2_decode_cdc_line_coding(mark_six, sizeof(mark_six),
	    &coding) == USB2_OK && coding.baud == 19200 &&
	    coding.parity == USB2_CDC_PARITY_MARK && coding.data_bits == 6);
	assert(usb2_decode_cdc_line_coding(space_sixteen, sizeof(space_sixteen),
	    &coding) == USB2_OK && coding.baud == 3000000 &&
	    coding.parity == USB2_CDC_PARITY_SPACE && coding.data_bits == 16);
	/* A short ordinary response cannot replace the last complete report. */
	assert(usb2_decode_cdc_line_coding(standard, sizeof(standard) - 1,
	    &coding) == USB2_INVALID);
	assert(coding.baud == 3000000 && coding.data_bits == 16);
	puts("USB2 CDC normal line-coding metadata passed");
	return 0;
}
