/* Metadata only: ordinary USB mass-storage profiles and SCSI replies. */
#include <assert.h>
#include <stdio.h>
#include "usb2.h"

int main(void)
{
	const uint8_t bot_config[] = {
		9, 2, 32, 0, 1, 1, 0, 0x80, 50,
		9, 4, 0, 0, 2, 8, 6, 0x50, 0,
		7, 5, 0x02, 2, 0, 2, 0,
		7, 5, 0x81, 2, 0, 2, 0
	};
	const uint8_t fullspeed_config[] = {
		9, 2, 32, 0, 1, 1, 0, 0x80, 50,
		9, 4, 0, 0, 2, 8, 6, 0x50, 0,
		7, 5, 0x81, 2, 64, 0, 0,
		7, 5, 0x02, 2, 64, 0, 0
	};
	const uint8_t csw_pass[] = {
		0x55, 0x53, 0x42, 0x53, 0x78, 0x56, 0x34, 0x12,
		0, 0, 0, 0, 0
	};
	const uint8_t csw_failed[] = {
		0x55, 0x53, 0x42, 0x53, 0x78, 0x56, 0x34, 0x12,
		0, 4, 0, 0, 1
	};
	const uint8_t csw_phase[] = {
		0x55, 0x53, 0x42, 0x53, 0x78, 0x56, 0x34, 0x12,
		0, 0, 0, 0, 2
	};
	/* READ CAPACITY(10): final LBA and logical block size, big endian. */
	const uint8_t capacity16g[] = { 0x01, 0xff, 0xff, 0xff, 0, 0, 2, 0 };
	const uint8_t capacity_one[] = { 0, 0, 0, 0, 0, 0, 2, 0 };
	const uint8_t needs_rc16[] = { 0xff, 0xff, 0xff, 0xff, 0, 0, 2, 0 };
	const uint8_t sector4k[] = { 0, 0, 0, 0, 0, 0, 0x10, 0 };
	struct usb2_mass_storage_candidate candidate = { 0 };
	struct usb2_bot_completion completion = { 0 };
	struct usb2_mass_capacity capacity = { 0 };

	assert(usb2_mass_storage_candidate(bot_config, sizeof(bot_config),
	    0, 0, &candidate) == USB2_OK);
	assert(candidate.input.address == 0x81 &&
	    candidate.output.address == 0x02 &&
	    candidate.input.max_packet_size == 512);
	assert(usb2_mass_storage_candidate(fullspeed_config, sizeof(fullspeed_config),
	    0, 0, &candidate) == USB2_OK);
	assert(candidate.input.max_packet_size == 64 &&
	    candidate.output.max_packet_size == 64);

	assert(usb2_mass_decode_csw(csw_pass, sizeof(csw_pass), 0x12345678,
	    1024, &completion) == USB2_OK);
	assert(completion.tag == 0x12345678 && completion.residue == 0 &&
	    completion.status == USB2_BOT_COMMAND_PASSED);
	assert(usb2_mass_decode_csw(csw_failed, sizeof(csw_failed), 0x12345678,
	    1024, &completion) == USB2_OK);
	assert(completion.residue == 1024 &&
	    completion.status == USB2_BOT_COMMAND_FAILED);
	assert(usb2_mass_decode_csw(csw_phase, sizeof(csw_phase), 0x12345678,
	    1024, &completion) == USB2_OK);
	assert(completion.status == USB2_BOT_PHASE_ERROR);

	assert(usb2_mass_decode_capacity10(capacity16g, sizeof(capacity16g),
	    &capacity) == USB2_OK);
	assert(capacity.last_lba == 0x01ffffff && capacity.block_size == 512 &&
	    capacity.bytes == UINT64_C(17179869184));
	assert(usb2_mass_decode_capacity10(capacity_one, sizeof(capacity_one),
	    &capacity) == USB2_OK);
	assert(capacity.bytes == 512);
	assert(usb2_mass_decode_capacity10(needs_rc16, sizeof(needs_rc16),
	    &capacity) == USB2_UNSUPPORTED);
	assert(capacity.bytes == 512);
	assert(usb2_mass_decode_capacity10(sector4k, sizeof(sector4k),
	    &capacity) == USB2_UNSUPPORTED);
	assert(capacity.bytes == 512);
	puts("USB2 BOT candidate/status and SCSI capacity metadata passed");
	return 0;
}
