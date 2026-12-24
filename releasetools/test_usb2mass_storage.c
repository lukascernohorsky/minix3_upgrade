/* Metadata only: ordinary USB mass-storage profiles and SCSI replies. */
#include <assert.h>
#include <stdio.h>
#include <string.h>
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
	const uint8_t inquiry_reply[USB2_MASS_INQUIRY_SIZE] = {
		0, 0x80, 5, 2, 31, 0, 0, 0,
		'M','I','N','I','X',' ',' ',' ',
		'U','S','B',' ','t','e','s','t',' ','d','i','s','k',' ',' ',' ',
		'1','.','2',' '
	};
	const uint8_t inquiry_cbw[USB2_MASS_CBW_SIZE] = {
		0x55, 0x53, 0x42, 0x43, 0x78, 0x56, 0x34, 0x12,
		36, 0, 0, 0, 0x80, 0, 6, 0x12, 0, 0, 0, 36, 0
	};
	const uint8_t capacity_cbw[USB2_MASS_CBW_SIZE] = {
		0x55, 0x53, 0x42, 0x43, 0x79, 0x56, 0x34, 0x12,
		8, 0, 0, 0, 0x80, 1, 10, 0x25
	};
	struct usb2_mass_storage_candidate candidate = { 0 };
	/* Ordinary SCSI current sense: removable media not present. */
	const uint8_t no_medium[18] = {
		0x70, 0, 0x02, 0, 0, 0, 0, 10, 0, 0, 0, 0,
		0x3a, 0, 0, 0, 0, 0
	};
	/* Deferred fixed-format information about an earlier medium read. */
	const uint8_t deferred_read[18] = {
		0xf1, 0, 0x03, 0, 0, 0x12, 0x34, 10, 0, 0, 0, 0,
		0x11, 0, 0, 0, 0, 0
	};
	/* A descriptor-format current sense header: unit attention. */
	const uint8_t changed_medium[] = {0x72, 0x06, 0x28, 0, 0, 0, 0, 0};
	struct usb2_mass_sense sense = { 0 };
	/* A 3 TiB 512e disk: logical 512, physical 4096-byte blocks. */
	const uint8_t rc16_3tib[USB2_MASS_CAPACITY16_SIZE] = {
		0, 0, 0, 1, 0x7f, 0xff, 0xff, 0xff,
		0, 0, 2, 0, 0, 3, 0, 0
	};
	/* A 16 GiB 4Kn medium with advertised provisioning metadata. */
	const uint8_t rc16_4kn[USB2_MASS_CAPACITY16_SIZE] = {
		0, 0, 0, 0, 0, 0x3f, 0xff, 0xff,
		0, 0, 0x10, 0, 0, 0, 0xc0, 0
	};
	struct usb2_mass_capacity16_metadata geometry = { 0 };
	/* Same ordinary 4Kn medium represented by a complete RC10 reply. */
	const uint8_t rc10_4kn[] = {0, 0x3f, 0xff, 0xff, 0, 0, 0x10, 0};
	struct usb2_mass_logical_geometry logical10 = { 0 }, logical16 = { 0 };
	/* Synthetic serial-page display metadata, not a real unit identity. */
	const uint8_t serial_padded[] = {
		0, 0x80, 0, 8, 'U', 'S', 'B', ' ', '1', '2', '3', ' '
	};
	const uint8_t serial_plain[] = {
		0, 0x80, 0, 5, 'S', 'N', '-', '4', '2'
	};
	const uint8_t serial_empty[] = {0, 0x80, 0, 0};
	uint8_t serial_full[4U + USB2_MASS_VPD_SERIAL_MAX] =
	    {0, 0x80, 0, USB2_MASS_VPD_SERIAL_MAX};
	struct usb2_mass_vpd_serial vpd = { 0 };
	size_t serial_index;
	/* Ordinary block-device VPD advertised page list. */
	const uint8_t vpd_advertised[] = {
		0, 0, 0, 6, 0, 0x80, 0x83, 0xb0, 0xb1, 0xb2
	};
	const uint8_t vpd_minimal[] = {0, 0, 0, 1, 0};
	struct usb2_mass_vpd_pages pages = { 0 };
	/* SBC-2 common fields and an extended block limits page. */
	const uint8_t vpd_limits[] = {
		0, 0xb0, 0, 12, 0, 0, 0, 8,
		0, 0, 4, 0, 0, 0, 1, 0
	};
	const uint8_t vpd_limits_extended[64] = {
		0, 0xb0, 0, 60, 0, 0, 0, 16,
		0, 0, 0, 0, 0, 0, 2, 0
	};
	struct usb2_mass_vpd_block_limits limits = { 0 };
	int supported = 0;
	struct usb2_bot_completion completion = { 0 };
	struct usb2_mass_capacity capacity = { 0 };
	struct usb2_mass_metadata_request request = { { 0 }, 0 };
	struct usb2_mass_inquiry inquiry = { 0 };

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
	assert(usb2_mass_build_metadata_request(USB2_MASS_STANDARD_INQUIRY,
	    0x12345678, 0, &request) == USB2_OK);
	assert(request.expected_bytes == USB2_MASS_INQUIRY_SIZE &&
	    memcmp(request.bytes, inquiry_cbw, sizeof(inquiry_cbw)) == 0);
	assert(usb2_mass_build_metadata_request(USB2_MASS_READ_CAPACITY10,
	    0x12345679, 1, &request) == USB2_OK);
	assert(request.expected_bytes == USB2_MASS_CAPACITY10_SIZE &&
	    memcmp(request.bytes, capacity_cbw, sizeof(capacity_cbw)) == 0);

	assert(usb2_mass_decode_inquiry(inquiry_reply, sizeof(inquiry_reply),
	    &inquiry) == USB2_OK);
	assert(inquiry.peripheral_qualifier == 0 &&
	    inquiry.peripheral_type == 0 && inquiry.removable == 1 &&
	    inquiry.version == 5 && inquiry.response_format == 2);
	assert(strcmp(inquiry.vendor, "MINIX") == 0);
	assert(strcmp(inquiry.product, "USB test disk") == 0);
	assert(strcmp(inquiry.revision, "1.2") == 0);
	assert(usb2_mass_decode_sense(no_medium, sizeof(no_medium),
	    &sense) == USB2_OK);
	assert(sense.format == USB2_MASS_SENSE_FIXED && !sense.deferred &&
	    sense.key == 2 && sense.asc == 0x3a && sense.ascq == 0 &&
	    !sense.information_valid && sense.information == 0);
	assert(usb2_mass_decode_sense(deferred_read, sizeof(deferred_read),
	    &sense) == USB2_OK);
	assert(sense.format == USB2_MASS_SENSE_FIXED && sense.deferred &&
	    sense.key == 3 && sense.asc == 0x11 &&
	    sense.information_valid && sense.information == 0x1234);
	assert(usb2_mass_decode_sense(changed_medium, sizeof(changed_medium),
	    &sense) == USB2_OK);
	assert(sense.format == USB2_MASS_SENSE_DESCRIPTOR &&
	    !sense.deferred && sense.key == 6 && sense.asc == 0x28 &&
	    !sense.information_valid && sense.information == 0);
	/* A partial ordinary response must not replace the prior metadata. */
	assert(usb2_mass_decode_sense(no_medium, sizeof(no_medium) - 1,
	    &sense) == USB2_TRANSFER);
	assert(sense.format == USB2_MASS_SENSE_DESCRIPTOR && sense.key == 6);
	assert(usb2_mass_decode_capacity16(rc16_3tib, sizeof(rc16_3tib),
	    &geometry) == USB2_OK);
	assert(geometry.last_lba == UINT64_C(0x17fffffff) &&
	    geometry.blocks == UINT64_C(0x180000000) &&
	    geometry.bytes == UINT64_C(3298534883328) &&
	    geometry.logical_block_size == 512 &&
	    geometry.physical_block_size == 4096 &&
	    geometry.logical_per_physical_exp == 3 &&
	    !geometry.provisioning_enabled && !geometry.deallocated_reads_zero);
	assert(usb2_mass_decode_capacity16(rc16_4kn, sizeof(rc16_4kn),
	    &geometry) == USB2_OK);
	assert(geometry.last_lba == UINT64_C(0x3fffff) &&
	    geometry.blocks == UINT64_C(0x400000) &&
	    geometry.bytes == UINT64_C(17179869184) &&
	    geometry.logical_block_size == 4096 &&
	    geometry.physical_block_size == 4096 &&
	    geometry.logical_per_physical_exp == 0 &&
	    geometry.lowest_aligned_lba == 0 &&
	    geometry.provisioning_enabled && geometry.deallocated_reads_zero);
	assert(usb2_mass_decode_capacity16(rc16_4kn, sizeof(rc16_4kn) - 1,
	    &geometry) == USB2_INVALID);
	assert(geometry.logical_block_size == 4096 &&
	    geometry.bytes == UINT64_C(17179869184));
	assert(usb2_mass_decode_vpd_serial(serial_padded,
	    sizeof(serial_padded), &vpd) == USB2_OK);
	assert(vpd.peripheral_qualifier == 0 && vpd.peripheral_type == 0 &&
	    vpd.advertised_length == 8 && vpd.text_length == 7 &&
	    strcmp(vpd.serial, "USB 123") == 0);
	assert(usb2_mass_decode_vpd_serial(serial_plain,
	    sizeof(serial_plain), &vpd) == USB2_OK);
	assert(vpd.advertised_length == 5 && vpd.text_length == 5 &&
	    strcmp(vpd.serial, "SN-42") == 0);
	assert(usb2_mass_decode_vpd_serial(serial_empty,
	    sizeof(serial_empty), &vpd) == USB2_OK);
	assert(!vpd.advertised_length && !vpd.text_length && vpd.serial[0] == 0);
	for (serial_index = 4; serial_index < sizeof(serial_full); serial_index++)
		serial_full[serial_index] = 'X';
	assert(usb2_mass_decode_vpd_serial(serial_full,
	    sizeof(serial_full), &vpd) == USB2_OK);
	assert(vpd.text_length == USB2_MASS_VPD_SERIAL_MAX &&
	    vpd.serial[USB2_MASS_VPD_SERIAL_MAX - 1] == 'X' &&
	    vpd.serial[USB2_MASS_VPD_SERIAL_MAX] == 0);
	assert(usb2_mass_decode_vpd_serial(serial_plain,
	    sizeof(serial_plain) - 1, &vpd) == USB2_TRANSFER &&
	    vpd.text_length == USB2_MASS_VPD_SERIAL_MAX);
	assert(usb2_mass_decode_vpd_pages(vpd_advertised,
	    sizeof(vpd_advertised), &pages) == USB2_OK);
	assert(pages.count == 6 && pages.peripheral_qualifier == 0 &&
	    pages.peripheral_type == 0);
	assert(usb2_mass_vpd_page_supported(&pages, 0x00, &supported) ==
	    USB2_OK && supported);
	assert(usb2_mass_vpd_page_supported(&pages, 0x80, &supported) ==
	    USB2_OK && supported);
	assert(usb2_mass_vpd_page_supported(&pages, 0x83, &supported) ==
	    USB2_OK && supported);
	assert(usb2_mass_vpd_page_supported(&pages, 0xb2, &supported) ==
	    USB2_OK && supported);
	assert(usb2_mass_vpd_page_supported(&pages, 0xb3, &supported) ==
	    USB2_OK && !supported);
	assert(usb2_mass_decode_vpd_pages(vpd_minimal,
	    sizeof(vpd_minimal), &pages) == USB2_OK && pages.count == 1);
	assert(usb2_mass_vpd_page_supported(&pages, 0x00, &supported) ==
	    USB2_OK && supported);
	assert(usb2_mass_vpd_page_supported(&pages, 0x80, &supported) ==
	    USB2_OK && !supported);
	/* A different VPD metadata page does not replace the page list. */
	assert(usb2_mass_decode_vpd_pages(serial_plain,
	    sizeof(serial_plain), &pages) == USB2_UNSUPPORTED &&
	    pages.count == 1);
	assert(usb2_mass_decode_logical_geometry(USB2_MASS_GEOMETRY_RC10,
	    capacity16g, sizeof(capacity16g), &logical10) == USB2_OK);
	assert(logical10.last_lba == UINT64_C(0x01ffffff) &&
	    logical10.blocks == UINT64_C(0x02000000) &&
	    logical10.logical_block_size == 512 &&
	    logical10.bytes == UINT64_C(17179869184));
	assert(usb2_mass_decode_logical_geometry(USB2_MASS_GEOMETRY_RC10,
	    rc10_4kn, sizeof(rc10_4kn), &logical10) == USB2_OK);
	assert(usb2_mass_decode_logical_geometry(USB2_MASS_GEOMETRY_RC16,
	    rc16_4kn, sizeof(rc16_4kn), &logical16) == USB2_OK);
	assert(logical10.last_lba == logical16.last_lba &&
	    logical10.blocks == logical16.blocks &&
	    logical10.logical_block_size == logical16.logical_block_size &&
	    logical10.bytes == logical16.bytes &&
	    logical16.logical_block_size == 4096 &&
	    logical16.bytes == UINT64_C(17179869184));
	/* Existing storage path remains limited to its original geometry. */
	assert(usb2_mass_decode_capacity10(rc10_4kn, sizeof(rc10_4kn),
	    &capacity) == USB2_UNSUPPORTED);
	assert(usb2_mass_decode_logical_geometry(USB2_MASS_GEOMETRY_RC10,
	    needs_rc16, sizeof(needs_rc16), &logical10) == USB2_UNSUPPORTED);
	assert(logical10.logical_block_size == 4096);
	assert(usb2_mass_decode_logical_geometry(USB2_MASS_GEOMETRY_RC16,
	    rc16_3tib, sizeof(rc16_3tib), &logical16) == USB2_OK &&
	    logical16.bytes == UINT64_C(3298534883328));
	assert(usb2_mass_decode_vpd_block_limits(vpd_limits,
	    sizeof(vpd_limits), &limits) == USB2_OK);
	assert(limits.optimal_granularity == 8 && limits.maximum_length == 1024 &&
	    limits.optimal_length == 256);
	assert(usb2_mass_decode_vpd_block_limits(vpd_limits_extended,
	    sizeof(vpd_limits_extended), &limits) == USB2_OK);
	assert(limits.optimal_granularity == 16 && !limits.maximum_length &&
	    limits.optimal_length == 512);
	/* A different VPD metadata page does not replace block limits. */
	assert(usb2_mass_decode_vpd_block_limits(vpd_minimal,
	    sizeof(vpd_minimal), &limits) == USB2_UNSUPPORTED);
	assert(limits.optimal_granularity == 16 && !limits.maximum_length &&
	    limits.optimal_length == 512);
	puts("USB2 BOT candidate/status, SCSI capacity, metadata requests, replies, VPD and sense passed");
	return 0;
}
