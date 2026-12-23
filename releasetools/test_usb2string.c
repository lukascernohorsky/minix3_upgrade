#include <assert.h>
#include <stdio.h>
#include "usb2.h"

int
main(void)
{
	const uint8_t languages[] = {6, 3, 0x09, 0x04, 0x05, 0x04};
	const uint8_t identity[] = {12, 3, 'C', 0, 0x0d, 0x01,
	    0x3d, 0xd8, 0x00, 0xde, '!', 0};
	const uint8_t empty[] = {2, 3};
	struct usb2_string_languages list;
	struct usb2_string_text text;
	uint8_t maximum[254] = {254, 3};
	size_t i;

	assert(usb2_decode_string_languages(languages, sizeof(languages),
	    &list) == USB2_OK);
	assert(list.count == 2 && list.language[0] == 0x0409 &&
	    list.language[1] == 0x0405);
	assert(usb2_decode_string_text(identity, sizeof(identity),
	    &text) == USB2_OK);
	assert(text.count == 4 && text.codepoint[0] == 'C' &&
	    text.codepoint[1] == 0x010d && text.codepoint[2] == 0x1f600 &&
	    text.codepoint[3] == '!');
	/* A short ordinary response is not a complete descriptor. */
	assert(usb2_decode_string_text(identity, sizeof(identity) - 2,
	    &text) == USB2_TRANSFER);
	assert(text.count == 4 && text.codepoint[2] == 0x1f600);
	assert(usb2_decode_string_text(empty, sizeof(empty), &text) == USB2_OK);
	assert(text.count == 0);

	for (i = 2; i < sizeof(maximum); i += 2)
		maximum[i] = 'A';
	assert(usb2_decode_string_text(maximum, sizeof(maximum), &text) ==
	    USB2_OK);
	assert(text.count == USB2_STRING_MAX_UNITS);
	for (i = 0; i < text.count; i++)
		assert(text.codepoint[i] == 'A');
	puts("USB2 standard language and Unicode text metadata passed");
	return 0;
}
