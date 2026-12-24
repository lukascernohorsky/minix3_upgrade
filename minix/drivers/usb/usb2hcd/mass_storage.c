/*
 * USB2 SCSI-transparent Bulk-Only Transport metadata, no device I/O.
 * Shares the existing MINIX USB storage wire/status constants and
 * READ CAPACITY(10) size/sector policy, without importing its ARM transport.
 */
#include "usb2.h"
#include "../usb_storage/scsi.h"
#include "../usb_storage/storage_limits.h"

#define USB_CLASS_MASS_STORAGE 8U
#define USB_STORAGE_SCSI_SUBCLASS 6U
#define USB_STORAGE_BOT_PROTOCOL 0x50U
#define USB_ENDPOINT_BULK 2U

/* Keep the independent byte encoders in step with the shared MINIX
 * transport constants; this is a build-time contract, not a wire cast.
 */
_Static_assert(sizeof(mass_storage_cbw) == USB2_MASS_CBW_SIZE,
    "USB storage CBW size");
_Static_assert(sizeof(mass_storage_csw) == USB2_MASS_CSW_SIZE,
    "USB storage CSW size");
_Static_assert(SCSI_INQUIRY_DATA_LEN == USB2_MASS_INQUIRY_SIZE,
    "SCSI inquiry length");
_Static_assert(SCSI_READ_CAPACITY_DATA_LEN == USB2_MASS_CAPACITY10_SIZE,
    "SCSI capacity length");
_Static_assert(SCSI_REQUEST_SENSE_DATA_LEN == USB2_MASS_FIXED_SENSE_SIZE,
    "SCSI fixed sense length");
_Static_assert(sizeof(((struct usb2_mass_inquiry *)0)->vendor) ==
    SCSI_INQUIRY_VENDOR_NAME_LEN + 1U, "SCSI vendor string");
_Static_assert(sizeof(((struct usb2_mass_inquiry *)0)->product) ==
    SCSI_INQUIRY_PRODUCT_NAME_LEN + 1U, "SCSI product string");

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

/* Normalize logical block geometry identically for both SCSI reply
 * formats. No request or storage transfer policy is inferred.
 */
enum usb2_result
usb2_mass_decode_logical_geometry(enum usb2_mass_capacity_format format,
    const uint8_t *data, size_t length, struct usb2_mass_logical_geometry *out)
{
	struct usb2_mass_logical_geometry geometry = { 0 };

	if (!data || !out)
		return USB2_INVALID;
	switch (format) {
	case USB2_MASS_GEOMETRY_RC10:
		if (length != USB2_MASS_CAPACITY10_SIZE)
			return USB2_INVALID;
		geometry.last_lba = big32(data);
		/* All-ones RC10 field means the full geometry is absent. */
		if (geometry.last_lba == UINT32_MAX)
			return USB2_UNSUPPORTED;
		geometry.logical_block_size = big32(data + 4);
		break;
	case USB2_MASS_GEOMETRY_RC16:
		if (length != USB2_MASS_CAPACITY16_SIZE)
			return USB2_INVALID;
		geometry.last_lba = ((uint64_t)big32(data) << 32) | big32(data + 4);
		geometry.logical_block_size = big32(data + 8);
		break;
	default:
		return USB2_INVALID;
	}
	if (!geometry.logical_block_size)
		return USB2_TRANSFER;
	if (geometry.last_lba == UINT64_MAX)
		return USB2_UNSUPPORTED;
	geometry.blocks = geometry.last_lba + 1U;
	if (geometry.blocks > UINT64_MAX / geometry.logical_block_size)
		return USB2_UNSUPPORTED;
	geometry.bytes = geometry.blocks * geometry.logical_block_size;
	*out = geometry;
	return USB2_OK;
}

/* Interpret complete READ CAPACITY(16) reply bytes as geometry only.
 * Separate from the existing restricted READ CAPACITY(10) storage path,
 * which remains unchanged. This routine builds or submits no command.
 */
enum usb2_result
usb2_mass_decode_capacity16(const uint8_t *data, size_t length,
    struct usb2_mass_capacity16_metadata *out)
{
	struct usb2_mass_capacity16_metadata capacity = { 0 };
	struct usb2_mass_logical_geometry geometry;
	enum usb2_result result;

	if (!out)
		return USB2_INVALID;
	result = usb2_mass_decode_logical_geometry(USB2_MASS_GEOMETRY_RC16,
	    data, length, &geometry);
	if (result != USB2_OK)
		return result;
	capacity.last_lba = geometry.last_lba;
	capacity.logical_block_size = geometry.logical_block_size;
	capacity.blocks = geometry.blocks;
	capacity.bytes = geometry.bytes;

	capacity.logical_per_physical_exp = data[13] & 0x0fU;
	capacity.physical_block_size = (uint64_t)capacity.logical_block_size <<
	    capacity.logical_per_physical_exp;
	capacity.lowest_aligned_lba = (uint16_t)(((uint16_t)(data[14] & 0x3fU)
	    << 8) | data[15]);
	capacity.provisioning_enabled = (data[14] & 0x80U) != 0;
	capacity.deallocated_reads_zero = (data[14] & 0x40U) != 0;
	*out = capacity;
	return USB2_OK;
}

static void
put_little32(uint8_t *p, uint32_t value)
{
	p[0] = (uint8_t)value;
	p[1] = (uint8_t)(value >> 8);
	p[2] = (uint8_t)(value >> 16);
	p[3] = (uint8_t)(value >> 24);
}

enum usb2_result
usb2_mass_build_metadata_request(enum usb2_mass_metadata_command command,
    uint32_t tag, unsigned lun, struct usb2_mass_metadata_request *out)
{
	struct usb2_mass_metadata_request request = { { 0 }, 0 };
	uint8_t *cdb = request.bytes + 15;
	uint8_t cdb_length;

	if (!out || lun > 15U)
		return USB2_INVALID;

	/* Reuse the existing SCSI constants and CDB setters. The CPU
	 * buffer only accepts these two data-in metadata operations, not
	 * arbitrary command bytes. The ARM transport path stays untouched.
	 */
	switch (command) {
	case USB2_MASS_STANDARD_INQUIRY:
		request.expected_bytes = SCSI_INQUIRY_DATA_LEN;
		cdb_length = SCSI_INQUIRY_CMD_LEN;
		SCSI_SET_INQUIRY_OP_CODE(cdb);
		SCSI_SET_INQUIRY_PAGE_CODE(cdb, 0);
		SCSI_SET_INQUIRY_ALLOC_LEN(cdb, SCSI_INQUIRY_DATA_LEN);
		break;
	case USB2_MASS_READ_CAPACITY10:
		request.expected_bytes = SCSI_READ_CAPACITY_DATA_LEN;
		cdb_length = SCSI_READ_CAPACITY_CMD_LEN;
		SCSI_SET_READ_CAPACITY_OP_CODE(cdb);
		SCSI_SET_READ_CAPACITY_LBA(cdb, 0U);
		break;
	default:
		return USB2_INVALID;
	}

	put_little32(request.bytes, CBW_SIGNATURE);
	put_little32(request.bytes + 4, tag);
	put_little32(request.bytes + 8, request.expected_bytes);
	request.bytes[12] = CBW_FLAGS_IN;
	request.bytes[13] = (uint8_t)lun;
	request.bytes[14] = cdb_length;
	*out = request;
	return USB2_OK;
}

/* Standard INQUIRY text fields are fixed-width, space-padded ASCII.
 * Preserve printable bytes, trim padding, and terminate independently
 * of device-provided contents. No device strings are logged here.
 */
static void
copy_inquiry_text(char *out, const uint8_t *src, size_t length)
{
	size_t i;

	for (i = 0; i < length; i++)
		out[i] = src[i] >= 32 && src[i] <= 126 ? (char)src[i] : '?';
	while (length && out[length - 1] == ' ')
		length--;
	out[length] = '\0';
}

enum usb2_result
usb2_mass_decode_inquiry(const uint8_t *data, size_t length,
    struct usb2_mass_inquiry *out)
{
	struct usb2_mass_inquiry inquiry = { 0 };

	if (!data || !out || length != SCSI_INQUIRY_DATA_LEN)
		return USB2_INVALID;
	/* Additional length counts bytes following byte four; the
	 * standard fixed-width identification fields end at byte 35.
	 */
	if (data[4] < SCSI_INQUIRY_DATA_LEN - 5)
		return USB2_TRANSFER;

	inquiry.peripheral_qualifier = (uint8_t)((data[0] >> 5) & 7U);
	inquiry.peripheral_type = data[0] & 31U;
	inquiry.removable = (data[1] & 0x80U) != 0;
	inquiry.version = data[2];
	inquiry.response_format = data[3] & 15U;
	copy_inquiry_text(inquiry.vendor, data + 8,
	    SCSI_INQUIRY_VENDOR_NAME_LEN);
	copy_inquiry_text(inquiry.product, data + 16,
	    SCSI_INQUIRY_PRODUCT_NAME_LEN);
	copy_inquiry_text(inquiry.revision, data + 32, 4);
	*out = inquiry;
	return USB2_OK;
}

/* VPD metadata decoders interpret the same complete page header. */
static enum usb2_result
decode_vpd_header(const uint8_t *data, size_t length, uint8_t page,
    size_t *payload_length)
{
	size_t declared;

	if (!data || length < 4)
		return USB2_INVALID;
	if (data[1] != page)
		return USB2_UNSUPPORTED;
	declared = ((size_t)data[2] << 8) | data[3];
	if (declared != length - 4)
		return USB2_TRANSFER;
	*payload_length = declared;
	return USB2_OK;
}

enum usb2_result
usb2_mass_decode_vpd_pages(const uint8_t *data, size_t length,
    struct usb2_mass_vpd_pages *out)
{
	struct usb2_mass_vpd_pages pages = { 0 };
	size_t count, i;
	uint8_t code;
	enum usb2_result result;

	if (!out)
		return USB2_INVALID;
	result = decode_vpd_header(data, length, 0, &count);
	if (result != USB2_OK)
		return result;
	/* The standard list advertises itself first and page codes in
	 * ascending order. Keep the narrow standard profile explicit.
	 */
	if (!count || count > USB2_MASS_VPD_PAGE_BITMAP_BYTES * 8U ||
	    data[4] != 0)
		return USB2_TRANSFER;
	for (i = 0; i < count; i++) {
		code = data[4 + i];
		if (i && code <= data[4 + i - 1])
			return USB2_TRANSFER;
		pages.bitmap[code / 8] |= (uint8_t)(1U << (code % 8));
	}
	pages.count = (uint16_t)count;
	pages.peripheral_qualifier = (uint8_t)((data[0] >> 5) & 7U);
	pages.peripheral_type = data[0] & 31U;
	*out = pages;
	return USB2_OK;
}

enum usb2_result
usb2_mass_vpd_page_supported(const struct usb2_mass_vpd_pages *pages,
    unsigned page, int *supported)
{
	if (!pages || !supported || page > UINT8_MAX)
		return USB2_INVALID;
	*supported = (pages->bitmap[page / 8] & (1U << (page % 8))) != 0;
	return USB2_OK;
}

/* The initial block-count fields are shared by the original SBC-2
 * layout and later extended block limits pages. Interpret only that
 * common prefix of a complete direct-access reply, never its I/O policy.
 */
enum usb2_result
usb2_mass_decode_vpd_block_limits(const uint8_t *data, size_t length,
    struct usb2_mass_vpd_block_limits *out)
{
	struct usb2_mass_vpd_block_limits limits = { 0 };
	size_t page_length;
	enum usb2_result result;

	if (!out)
		return USB2_INVALID;
	result = decode_vpd_header(data, length, 0xb0U, &page_length);
	if (result != USB2_OK)
		return result;
	if (data[0] != 0 || page_length < 12)
		return USB2_UNSUPPORTED;
	limits.optimal_granularity = (uint16_t)(((uint16_t)data[6] << 8) | data[7]);
	limits.maximum_length = big32(data + 8);
	limits.optimal_length = big32(data + 12);
	*out = limits;
	return USB2_OK;
}

/* Decode only the complete standard unit serial number VPD page.
 * Restrict to printable ASCII and the reference serial field bound;
 * an absent or blank serial is not a unique unit identifier.
 */
enum usb2_result
usb2_mass_decode_vpd_serial(const uint8_t *data, size_t length,
    struct usb2_mass_vpd_serial *out)
{
	struct usb2_mass_vpd_serial serial = { 0 };
	size_t page_length, i;
	enum usb2_result result;

	if (!out)
		return USB2_INVALID;
	result = decode_vpd_header(data, length, 0x80U, &page_length);
	if (result != USB2_OK)
		return result;
	if (page_length > USB2_MASS_VPD_SERIAL_MAX)
		return USB2_UNSUPPORTED;
	for (i = 0; i < page_length; i++)
		if (data[4 + i] < 32 || data[4 + i] > 126)
			return USB2_TRANSFER;

	serial.peripheral_qualifier = (uint8_t)((data[0] >> 5) & 7U);
	serial.peripheral_type = data[0] & 31U;
	serial.advertised_length = (uint16_t)page_length;
	copy_inquiry_text(serial.serial, data + 4, page_length);
	while (page_length && data[4 + page_length - 1] == ' ')
		page_length--;
	serial.text_length = (uint16_t)page_length;
	*out = serial;
	return USB2_OK;
}

/* Decode response-code 0x70/0x71 fixed sense or 0x72/0x73 descriptor
 * sense. Both carry additional-sense-length in byte seven. Extension
 * descriptors are deliberately not interpreted.
 */
enum usb2_result
usb2_mass_decode_sense(const uint8_t *data, size_t length,
    struct usb2_mass_sense *out)
{
	struct usb2_mass_sense sense = { 0 };
	uint8_t response;

	if (!data || !out || length < 8)
		return USB2_INVALID;
	if (length != 8U + data[7])
		return USB2_TRANSFER;

	response = data[0] & 0x7fU;
	switch (response) {
	case 0x70:
	case 0x71:
		if (length < USB2_MASS_FIXED_SENSE_SIZE)
			return USB2_TRANSFER;
		sense.format = USB2_MASS_SENSE_FIXED;
		sense.deferred = response == 0x71;
		sense.key = data[2] & 0x0fU;
		sense.asc = data[12];
		sense.ascq = data[13];
		sense.information_valid = (data[0] & 0x80U) != 0;
		if (sense.information_valid)
			sense.information = big32(data + 3);
		break;
	case 0x72:
	case 0x73:
		if (data[0] != response)
			return USB2_TRANSFER;
		sense.format = USB2_MASS_SENSE_DESCRIPTOR;
		sense.deferred = response == 0x73;
		sense.key = data[1] & 0x0fU;
		sense.asc = data[2];
		sense.ascq = data[3];
		break;
	default:
		return USB2_UNSUPPORTED;
	}
	*out = sense;
	return USB2_OK;
}
