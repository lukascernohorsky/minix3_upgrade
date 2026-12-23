/*
 * USB2 SCSI-transparent Bulk-Only Transport metadata, no device I/O.
 * Shares the existing MINIX USB storage wire/status constants and
 * READ CAPACITY(10) size/sector policy, without importing its ARM transport.
 */
#include "usb2.h"
#include "../usb_storage/bulk.h"
#include "../usb_storage/storage_limits.h"

#define USB_CLASS_MASS_STORAGE 8U
#define USB_STORAGE_SCSI_SUBCLASS 6U
#define USB_STORAGE_BOT_PROTOCOL 0x50U
#define USB_ENDPOINT_BULK 2U

enum usb2_result
usb2_mass_storage_candidate(const uint8_t *data, size_t length,
    unsigned number, unsigned alternate,
    struct usb2_mass_storage_candidate *out)
{
	struct usb2_mass_storage_candidate candidate = { 0 };
	struct usb2_endpoint_descriptor endpoint;
	unsigned index, input_count = 0, output_count = 0;
	enum usb2_result result;

	if (!out)
		return USB2_INVALID;
	result = usb2_find_interface(data, length, number, alternate,
	    &candidate.interface);
	if (result != USB2_OK)
		return result;

	if (candidate.interface.interface_class != USB_CLASS_MASS_STORAGE ||
	    candidate.interface.interface_subclass != USB_STORAGE_SCSI_SUBCLASS ||
	    candidate.interface.interface_protocol != USB_STORAGE_BOT_PROTOCOL ||
	    candidate.interface.endpoints != 2)
		return USB2_UNSUPPORTED;

	/* Match the one bulk IN/OUT pair. Actual device speed/profile and
	 * controller endpoint setup remain future transport responsibilities.
	 */
	for (index = 0; index < candidate.interface.endpoints; index++) {
		result = usb2_find_endpoint(data, length, number, alternate,
		    index, &endpoint);
		if (result != USB2_OK)
			return result;
		if (endpoint.attributes != USB_ENDPOINT_BULK ||
		    (endpoint.address & 0x70U) || !(endpoint.address & 0x0fU))
			return USB2_UNSUPPORTED;
		switch (endpoint.max_packet_size) {
		case 8:
		case 16:
		case 32:
		case 64:
		case 512:
			break;
		default:
			return USB2_UNSUPPORTED;
		}
		if (endpoint.address & 0x80U) {
			if (++input_count != 1)
				return USB2_UNSUPPORTED;
			candidate.input = endpoint;
		} else {
			if (++output_count != 1)
				return USB2_UNSUPPORTED;
			candidate.output = endpoint;
		}
	}
	if (input_count != 1 || output_count != 1)
		return USB2_UNSUPPORTED;

	*out = candidate;
	return USB2_OK;
}

static uint32_t
little32(const uint8_t *p)
{
	return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
	    ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static uint32_t
big32(const uint8_t *p)
{
	return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
	    ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

enum usb2_result
usb2_mass_decode_csw(const uint8_t *data, size_t length, uint32_t expected_tag,
    uint32_t requested_bytes, struct usb2_bot_completion *out)
{
	struct usb2_bot_completion completion = { 0 };

	if (!data || !out || length != USB2_MASS_CSW_SIZE)
		return USB2_INVALID;
	if (little32(data) != CSW_SIGNATURE)
		return USB2_TRANSFER;

	completion.tag = little32(data + 4);
	completion.residue = little32(data + 8);
	if (completion.tag != expected_tag || completion.residue > requested_bytes)
		return USB2_TRANSFER;

	switch (data[12]) {
	case CSW_STATUS_GOOD:
		completion.status = USB2_BOT_COMMAND_PASSED;
		break;
	case CSWS_TATUS_FAILED:
		completion.status = USB2_BOT_COMMAND_FAILED;
		break;
	case CSW_STATUS_PHASE:
		completion.status = USB2_BOT_PHASE_ERROR;
		break;
	default:
		return USB2_TRANSFER;
	}
	*out = completion;
	return USB2_OK;
}

enum usb2_result
usb2_mass_decode_capacity10(const uint8_t *data, size_t length,
    struct usb2_mass_capacity *out)
{
	struct usb2_mass_capacity capacity = { 0 };

	if (!data || !out || length != USB2_MASS_CAPACITY10_SIZE)
		return USB2_INVALID;
	capacity.last_lba = big32(data);
	capacity.block_size = big32(data + 4);

	/* Preserve the existing MINIX 512-byte-sector and RC10 limit.
	 * RC16 and other logical sector sizes need separate qualification.
	 */
	if (usb_storage_capacity(capacity.last_lba, capacity.block_size,
	    &capacity.bytes) != 0)
		return USB2_UNSUPPORTED;

	*out = capacity;
	return USB2_OK;
}
