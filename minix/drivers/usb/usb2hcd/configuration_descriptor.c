/* Native USB 2.0 standard configuration metadata; no I/O. */
#include "usb2.h"

#define USB2_DESCRIPTOR_CONFIGURATION 2U
#define USB2_DESCRIPTOR_INTERFACE 4U
#define USB2_DESCRIPTOR_ENDPOINT 5U
#define USB2_DESCRIPTOR_OTHER_SPEED 7U
#define USB2_DESCRIPTOR_INTERFACE_ASSOCIATION 11U
#define USB2_HID_CLASS 3U
#define USB2_HID_DESCRIPTOR 0x21U
#define USB2_HID_REPORT_DESCRIPTOR 0x22U
#define USB2_HID_PHYSICAL_DESCRIPTOR 0x23U
#define USB2_HID_FIXED_SIZE 6U
#define USB2_HID_SUBORDINATE_SIZE 3U

static enum usb2_result
decode_configuration_header(const uint8_t *data, size_t length,
    unsigned type, struct usb2_configuration_descriptor *out)
{
	struct usb2_configuration_descriptor desc = { 0 };

	if (!data || !out || length != USB2_CONFIGURATION_DESCRIPTOR_SIZE)
		return USB2_INVALID;
	if (data[0] != USB2_CONFIGURATION_DESCRIPTOR_SIZE ||
	    data[1] != type)
		return USB2_TRANSFER;

	desc.total_length = (uint16_t)(data[2] | ((uint16_t)data[3] << 8));
	desc.interfaces = data[4];
	desc.configuration_value = data[5];
	desc.configuration_string = data[6];
	desc.attributes = data[7];
	desc.max_power_ma = (uint16_t)(2U * data[8]);
	if (desc.total_length < USB2_CONFIGURATION_DESCRIPTOR_SIZE ||
	    desc.interfaces == 0 || desc.configuration_value == 0 ||
	    !(desc.attributes & 0x80U))
		return USB2_TRANSFER;

	*out = desc;
	return USB2_OK;
}

enum usb2_result
usb2_decode_configuration_header(const uint8_t *data, size_t length,
    struct usb2_configuration_descriptor *out)
{
	return decode_configuration_header(data, length,
	    USB2_DESCRIPTOR_CONFIGURATION, out);
}

static enum usb2_result
decode_configuration(const uint8_t *data, size_t length,
    unsigned header_type, struct usb2_configuration_summary *out)
{
	struct usb2_configuration_summary summary = { { 0 }, 0, 0 };
	uint8_t defaults[32] = { 0 };
	unsigned default_count = 0, expected_endpoints = 0, endpoints = 0;
	unsigned interface, alternate, seen_interface = 0;
	size_t pos;
	enum usb2_result result;

	if (!data || !out || length < USB2_CONFIGURATION_DESCRIPTOR_SIZE)
		return USB2_INVALID;
	result = decode_configuration_header(data,
	    USB2_CONFIGURATION_DESCRIPTOR_SIZE, header_type, &summary.header);
	if (result != USB2_OK)
		return result;
	if (length != summary.header.total_length)
		return USB2_TRANSFER;

	/* All class/vendor-specific descriptors are kept opaque. Standard
	 * interface counts refer to distinct interface numbers rather than
	 * the number of alternate descriptors. Endpoint counts belong to
	 * the current alternate interface.
	 */
	pos = USB2_CONFIGURATION_DESCRIPTOR_SIZE;
	while (pos < length) {
		uint8_t size, type;

		if (length - pos < 2)
			return USB2_TRANSFER;
		size = data[pos];
		type = data[pos + 1];
		if (size < 2 || size > length - pos)
			return USB2_TRANSFER;

		switch (type) {
		case USB2_DESCRIPTOR_CONFIGURATION:
		case USB2_DESCRIPTOR_OTHER_SPEED:
			return USB2_TRANSFER;
		case USB2_DESCRIPTOR_INTERFACE:
			if (size != 9 || (seen_interface &&
			    endpoints != expected_endpoints))
				return USB2_TRANSFER;
			interface = data[pos + 2];
			alternate = data[pos + 3];
			if (interface >= summary.header.interfaces)
				return USB2_TRANSFER;
			if (alternate == 0) {
				uint8_t mask = (uint8_t)(1U << (interface % 8));
				if (defaults[interface / 8] & mask)
					return USB2_TRANSFER;
				defaults[interface / 8] |= mask;
				default_count++;
			}
			expected_endpoints = data[pos + 4];
			endpoints = 0;
			seen_interface = 1;
			summary.interface_descriptors++;
			break;
		case USB2_DESCRIPTOR_ENDPOINT:
			if (size < 7 || !seen_interface ||
			    endpoints >= expected_endpoints)
				return USB2_TRANSFER;
			endpoints++;
			summary.endpoint_descriptors++;
			break;
		default:
			break;
		}
		pos += size;
	}
	if (!seen_interface || endpoints != expected_endpoints ||
	    default_count != summary.header.interfaces)
		return USB2_TRANSFER;

	*out = summary;
	return USB2_OK;
}

enum usb2_result
usb2_decode_configuration(const uint8_t *data, size_t length,
    struct usb2_configuration_summary *out)
{
	return decode_configuration(data, length,
	    USB2_DESCRIPTOR_CONFIGURATION, out);
}

enum usb2_result
usb2_configuration_power(const uint8_t *data, size_t length,
    struct usb2_configuration_power *out)
{
	struct usb2_configuration_summary summary;
	struct usb2_configuration_power power = { 0 };
	enum usb2_result result;

	if (!out)
		return USB2_INVALID;
	result = usb2_decode_configuration(data, length, &summary);
	if (result != USB2_OK)
		return result;
	power.max_bus_current_ma = summary.header.max_power_ma;
	power.self_powered = (summary.header.attributes & 0x40U) != 0;
	power.remote_wakeup = (summary.header.attributes & 0x20U) != 0;
	*out = power;
	return USB2_OK;
}

enum usb2_result
usb2_decode_other_speed_configuration(const uint8_t *data, size_t length,
    struct usb2_configuration_summary *out)
{
	return decode_configuration(data, length,
	    USB2_DESCRIPTOR_OTHER_SPEED, out);
}

/* Find the function group containing an interface number. Check each
 * association against the complete, current-speed configuration, without
 * selecting or binding any interface. The basic configuration decoder
 * intentionally leaves association-specific semantics to this lookup.
 */
enum usb2_result
usb2_find_interface_association(const uint8_t *data, size_t length,
    unsigned interface, struct usb2_interface_association *out)
{
	struct usb2_configuration_summary summary;
	struct usb2_interface_association selected = { 0 };
	uint8_t seen[32] = { 0 }, grouped[32] = { 0 };
	unsigned first, count, number;
	size_t pos;
	uint8_t bit;
	enum usb2_result result;

	if (!out || interface > UINT8_MAX)
		return USB2_INVALID;
	result = usb2_decode_configuration(data, length, &summary);
	if (result != USB2_OK)
		return result;
	if (interface >= summary.header.interfaces)
		return USB2_NOT_FOUND;

	for (pos = USB2_CONFIGURATION_DESCRIPTOR_SIZE; pos < length;
	    pos += data[pos]) {
		switch (data[pos + 1]) {
		case USB2_DESCRIPTOR_INTERFACE:
			number = data[pos + 2];
			seen[number / 8] |= (uint8_t)(1U << (number % 8));
			break;
		case USB2_DESCRIPTOR_INTERFACE_ASSOCIATION:
			if (data[pos] != USB2_INTERFACE_ASSOCIATION_SIZE)
				return USB2_TRANSFER;
			first = data[pos + 2];
			count = data[pos + 3];
			if (!count || first >= summary.header.interfaces ||
			    count > summary.header.interfaces - first)
				return USB2_TRANSFER;
			/* Associations precede their members. Groups must
			 * not overlap with each other.
			 */
			for (number = first; number < first + count; number++) {
				bit = (uint8_t)(1U << (number % 8));
				if ((seen[number / 8] | grouped[number / 8]) & bit)
					return USB2_TRANSFER;
				grouped[number / 8] |= bit;
			}
			if (interface >= first && interface < first + count) {
				selected.first_interface = (uint8_t)first;
				selected.interfaces = (uint8_t)count;
				selected.function_class = data[pos + 4];
				selected.function_subclass = data[pos + 5];
				selected.function_protocol = data[pos + 6];
				selected.function_string = data[pos + 7];
			}
			break;
		default:
			break;
		}
	}
	if (!selected.interfaces)
		return USB2_NOT_FOUND;
	*out = selected;
	return USB2_OK;
}

/* Validate the entire stream first and identify the selected interface's
 * descriptor interval without exposing a caller-visible byte pointer.
 * The caller must supply a stable, CPU-owned response throughout lookup.
 */
static enum usb2_result
find_interface_span(const uint8_t *data, size_t length, unsigned number,
    unsigned alternate, size_t *first, size_t *last)
{
	struct usb2_configuration_summary summary;
	size_t pos, begin, end;
	enum usb2_result result;

	if (number > UINT8_MAX || alternate > UINT8_MAX)
		return USB2_INVALID;
	result = usb2_decode_configuration(data, length, &summary);
	if (result != USB2_OK)
		return result;

	begin = length;
	end = length;
	for (pos = USB2_CONFIGURATION_DESCRIPTOR_SIZE; pos < length;
	    pos += data[pos]) {
		if (data[pos + 1] != USB2_DESCRIPTOR_INTERFACE)
			continue;
		if (begin != length && end == length)
			end = pos;
		if (data[pos + 2] != number || data[pos + 3] != alternate)
			continue;
		/* Ambiguous interface identity is not a class selection. */
		if (begin != length)
			return USB2_TRANSFER;
		begin = pos;
	}
	if (begin == length)
		return USB2_NOT_FOUND;

	*first = begin;
	*last = end;
	return USB2_OK;
}

enum usb2_result
usb2_find_interface(const uint8_t *data, size_t length, unsigned number,
    unsigned alternate, struct usb2_interface_descriptor *out)
{
	struct usb2_interface_descriptor desc = { 0 };
	size_t first, last;
	enum usb2_result result;

	if (!out)
		return USB2_INVALID;
	result = find_interface_span(data, length, number, alternate,
	    &first, &last);
	if (result != USB2_OK)
		return result;

	desc.number = data[first + 2];
	desc.alternate = data[first + 3];
	desc.endpoints = data[first + 4];
	desc.interface_class = data[first + 5];
	desc.interface_subclass = data[first + 6];
	desc.interface_protocol = data[first + 7];
	desc.interface_string = data[first + 8];
	*out = desc;
	return USB2_OK;
}

enum usb2_result
usb2_find_endpoint(const uint8_t *data, size_t length, unsigned number,
    unsigned alternate, unsigned index, struct usb2_endpoint_descriptor *out)
{
	struct usb2_endpoint_descriptor desc = { 0 };
	size_t first, last, pos;
	unsigned endpoint = 0;
	enum usb2_result result;

	if (!out)
		return USB2_INVALID;
	result = find_interface_span(data, length, number, alternate,
	    &first, &last);
	if (result != USB2_OK)
		return result;
	if (index >= data[first + 4])
		return USB2_NOT_FOUND;

	for (pos = first + data[first]; pos < last; pos += data[pos]) {
		if (data[pos + 1] != USB2_DESCRIPTOR_ENDPOINT)
			continue;
		if (endpoint++ != index)
			continue;
		desc.address = data[pos + 2];
		desc.attributes = data[pos + 3];
		desc.max_packet_size = (uint16_t)(data[pos + 4] |
		    ((uint16_t)data[pos + 5] << 8));
		desc.interval = data[pos + 6];
		*out = desc;
		return USB2_OK;
	}
	/* The complete-stream validator requires the advertised endpoint
	 * count; the stable response should contain the requested index.
	 */
	return USB2_TRANSFER;
}

enum usb2_result
usb2_decode_hid_class_descriptor(const uint8_t *data, size_t length,
    struct usb2_hid_class_descriptor *out)
{
	struct usb2_hid_class_descriptor hid = { 0 };
	size_t pos;
	unsigned i;
	uint16_t subordinate_length;

	if (!data || !out || length < USB2_HID_FIXED_SIZE)
		return USB2_INVALID;
	if (data[1] != USB2_HID_DESCRIPTOR || data[0] != length ||
	    data[5] == 0 || length != USB2_HID_FIXED_SIZE +
	    (size_t)data[5] * USB2_HID_SUBORDINATE_SIZE)
		return USB2_TRANSFER;

	hid.hid_version = (uint16_t)(data[2] | ((uint16_t)data[3] << 8));
	hid.country_code = data[4];
	hid.subordinate_count = data[5];
	/* This narrow metadata helper accepts the standard mandatory
	 * report entry first, followed by optional physical descriptor
	 * entries. No descriptor body is read or fetched here.
	 */
	pos = USB2_HID_FIXED_SIZE;
	for (i = 0; i < hid.subordinate_count;
	    i++, pos += USB2_HID_SUBORDINATE_SIZE) {
		subordinate_length = (uint16_t)(data[pos + 1] |
		    ((uint16_t)data[pos + 2] << 8));
		if (!subordinate_length)
			return USB2_TRANSFER;
		if (i == 0 && data[pos] == USB2_HID_REPORT_DESCRIPTOR)
			hid.report_length = subordinate_length;
		else if (i != 0 && data[pos] == USB2_HID_PHYSICAL_DESCRIPTOR)
			hid.physical_count++;
		else
			return USB2_UNSUPPORTED;
	}
	*out = hid;
	return USB2_OK;
}

enum usb2_result
usb2_find_hid_class_descriptor(const uint8_t *data, size_t length,
    unsigned number, unsigned alternate,
    struct usb2_hid_class_descriptor *out)
{
	size_t first, last, pos, found;
	enum usb2_result result;

	if (!out)
		return USB2_INVALID;
	result = find_interface_span(data, length, number, alternate,
	    &first, &last);
	if (result != USB2_OK)
		return result;

	/* Type 0x21 has class-specific meanings: do not mistake another
	 * class interface's descriptor for a HID class descriptor.
	 */
	if (data[first + 5] != USB2_HID_CLASS)
		return USB2_UNSUPPORTED;
	found = last;
	for (pos = first + data[first]; pos < last; pos += data[pos]) {
		if (data[pos + 1] != USB2_HID_DESCRIPTOR)
			continue;
		if (found != last)
			return USB2_TRANSFER;
		found = pos;
	}
	if (found == last)
		return USB2_NOT_FOUND;

	return usb2_decode_hid_class_descriptor(data + found,
	    data[found], out);
}

/* Single subordinate member Union, shared by ACM and ECM metadata. */
static enum usb2_result
decode_cdc_single_union(const uint8_t *data, unsigned size, unsigned control,
    uint8_t *member)
{
	if (size < 5 || data[3] != control)
		return USB2_TRANSFER;
	if (size != 5)
		return USB2_UNSUPPORTED;
	if (data[4] == control)
		return USB2_TRANSFER;
	*member = data[4];
	return USB2_OK;
}

/* CDC functional descriptors are interface-scoped, not configuration-wide.
 * A single-member Union identifies the associated data interface number;
 * its default alternate must describe the CDC data class. Capabilities
 * remain raw metadata, never a request, endpoint setup or binding decision.
 */
enum usb2_result
usb2_find_cdc_acm(const uint8_t *data, size_t length, unsigned number,
    unsigned alternate, struct usb2_cdc_acm_metadata *out)
{
	struct usb2_cdc_acm_metadata meta = { 0 };
	struct usb2_interface_descriptor data_iface;
	size_t first, last, pos;
	int header = 0, acm = 0, union_seen = 0;
	enum usb2_result result;

	if (!out)
		return USB2_INVALID;
	result = find_interface_span(data, length, number, alternate,
	    &first, &last);
	if (result != USB2_OK)
		return result;
	/* Communication class, Abstract Control Model subclass. */
	if (data[first + 5] != 2 || data[first + 6] != 2)
		return USB2_UNSUPPORTED;
	meta.control_interface = (uint8_t)number;

	for (pos = first + data[first]; pos < last; pos += data[pos]) {
		if (data[pos + 1] != 0x24)
			continue;
		if (data[pos] < 3)
			return USB2_TRANSFER;
		switch (data[pos + 2]) {
		case 0:	/* Header */
			if (data[pos] != 5 || header)
				return USB2_TRANSFER;
			meta.cdc_version = (uint16_t)(data[pos + 3] |
			    ((uint16_t)data[pos + 4] << 8));
			header = 1;
			break;
		case 1:	/* Call Management, optional */
			if (data[pos] != 5 || meta.call_management_present)
				return USB2_TRANSFER;
			meta.call_management_present = 1;
			meta.call_capabilities = data[pos + 3];
			meta.call_data_interface = data[pos + 4];
			break;
		case 2:	/* Abstract Control Management */
			if (data[pos] != 4 || acm)
				return USB2_TRANSFER;
			meta.acm_capabilities = data[pos + 3];
			acm = 1;
			break;
		case 6:	/* Union (one subordinate interface only) */
			if (union_seen)
				return USB2_TRANSFER;
			result = decode_cdc_single_union(data + pos, data[pos],
			    number, &meta.data_interface);
			if (result != USB2_OK)
				return result;
			union_seen = 1;
			break;
		default:
			break;
		}
	}
	if (!header || !acm || !union_seen)
		return USB2_NOT_FOUND;

	result = usb2_find_interface(data, length, meta.data_interface, 0,
	    &data_iface);
	if (result != USB2_OK)
		return result;
	if (data_iface.interface_class != 0x0a)
		return USB2_UNSUPPORTED;
	if (meta.call_management_present && (meta.call_capabilities & 2U) &&
	    meta.call_data_interface != meta.data_interface)
		return USB2_TRANSFER;

	*out = meta;
	return USB2_OK;
}

/* Narrow UVC VideoControl header, scoped by the caller to class context.
 * Only the ordinary single streaming-interface layout is decoded.
 */
enum usb2_result
usb2_decode_uvc_vc_header(const uint8_t *data, size_t length,
    struct usb2_uvc_vc_header *out)
{
	struct usb2_uvc_vc_header header = { 0 };

	if (!data || !out || length < 12)
		return USB2_INVALID;
	if (data[0] != length || data[1] != 0x24U || data[2] != 1)
		return USB2_TRANSFER;
	if (data[11] != 1)
		return USB2_UNSUPPORTED;
	if (length != USB2_UVC_SINGLE_VC_HEADER_SIZE)
		return USB2_TRANSFER;
	header.version_bcd = (uint16_t)(data[3] | ((uint16_t)data[4] << 8));
	if (header.version_bcd != 0x0100 && header.version_bcd != 0x0110)
		return USB2_UNSUPPORTED;
	header.class_total_length = (uint16_t)(data[5] |
	    ((uint16_t)data[6] << 8));
	if (header.class_total_length < length)
		return USB2_TRANSFER;
	header.clock_hz = (uint32_t)data[7] | ((uint32_t)data[8] << 8) |
	    ((uint32_t)data[9] << 16) | ((uint32_t)data[10] << 24);
	header.streaming_interface = data[12];
	*out = header;
	return USB2_OK;
}

/* Match two ordinary uncompressed GUIDs and the MJPEG format subtype.
 * Interpret the class-scoped CPU snapshot without configuring a stream.
 */
enum usb2_result
usb2_decode_uvc_format_metadata(const uint8_t *data, size_t length,
    struct usb2_uvc_format_metadata *out)
{
	static const uint8_t suffix[] = {
		0, 0, 0x10, 0, 0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71
	};
	struct usb2_uvc_format_metadata meta = { 0 };
	size_t i;

	if (!data || !out || length < 5)
		return USB2_INVALID;
	if (data[0] != length || data[1] != 0x24U)
		return USB2_TRANSFER;
	switch (data[2]) {
	case 4: /* uncompressed */
		if (length != 27)
			return USB2_TRANSFER;
		for (i = 0; i < sizeof(suffix); i++)
			if (data[9 + i] != suffix[i])
				return USB2_UNSUPPORTED;
		if (data[5] == 'Y' && data[6] == 'U' && data[7] == 'Y' &&
		    data[8] == '2' && data[21] == 16)
			meta.kind = USB2_UVC_FORMAT_YUY2;
		else if (data[5] == 'N' && data[6] == 'V' && data[7] == '1' &&
		    data[8] == '2' && data[21] == 12)
			meta.kind = USB2_UVC_FORMAT_NV12;
		else
			return USB2_UNSUPPORTED;
		meta.bits_per_pixel = data[21];
		meta.default_frame = data[22];
		break;
	case 6: /* MJPEG */
		if (length != 11)
			return USB2_TRANSFER;
		meta.kind = USB2_UVC_FORMAT_MJPEG;
		meta.default_frame = data[6];
		break;
	default:
		return USB2_UNSUPPORTED;
	}
	meta.format_index = data[3];
	meta.frame_count = data[4];
	if (!meta.format_index || !meta.frame_count || !meta.default_frame ||
	    meta.default_frame > meta.frame_count)
		return USB2_TRANSFER;
	*out = meta;
	return USB2_OK;
}

/* Uncompressed and MJPEG frame descriptors share the dimensions prefix.
 * Check the complete discrete/continuous interval layout, but leave all
 * timing and buffer-size fields opaque. No image bytes are interpreted.
 */
enum usb2_result
usb2_decode_uvc_frame_metadata(const uint8_t *data, size_t length,
    enum usb2_uvc_format_kind kind, struct usb2_uvc_frame_metadata *out)
{
	struct usb2_uvc_frame_metadata meta = { 0 };
	size_t intervals;
	uint8_t subtype;

	if (!data || !out || length < 26)
		return USB2_INVALID;
	switch (kind) {
	case USB2_UVC_FORMAT_YUY2:
	case USB2_UVC_FORMAT_NV12:
		subtype = 5;
		break;
	case USB2_UVC_FORMAT_MJPEG:
		subtype = 7;
		break;
	default:
		return USB2_UNSUPPORTED;
	}
	if (data[0] != length || data[1] != 0x24U || data[2] != subtype)
		return USB2_TRANSFER;
	intervals = data[25] ? data[25] : 3U;
	if (length != 26U + 4U * intervals)
		return USB2_TRANSFER;
	meta.frame_index = data[3];
	meta.width = (uint16_t)(data[5] | ((uint16_t)data[6] << 8));
	meta.height = (uint16_t)(data[7] | ((uint16_t)data[8] << 8));
	if (!meta.frame_index || !meta.width || !meta.height)
		return USB2_TRANSFER;
	*out = meta;
	return USB2_OK;
}

static uint32_t
uvc_le32(const uint8_t *p)
{
	return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
	    ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

enum usb2_result
usb2_decode_uvc_frame_timing(const uint8_t *data, size_t length,
    enum usb2_uvc_format_kind kind, struct usb2_uvc_frame_timing *out)
{
	struct usb2_uvc_frame_timing timing = { 0 };
	struct usb2_uvc_frame_metadata frame;
	enum usb2_result status;
	uint32_t interval;
	unsigned i;
	int found = 0;

	if (!out) return USB2_INVALID;
	status = usb2_decode_uvc_frame_metadata(data, length, kind, &frame);
	if (status != USB2_OK) return status;
	timing.default_interval = uvc_le32(data + 21);
	timing.discrete_count = data[25];
	if (timing.discrete_count) {
		for (i = 0; i < timing.discrete_count; i++) {
			interval = uvc_le32(data + 26 + 4*i);
			if (!interval) return USB2_TRANSFER;
			if (!i || interval < timing.min_interval) timing.min_interval = interval;
			if (!i || interval > timing.max_interval) timing.max_interval = interval;
			if (interval == timing.default_interval) found = 1;
		}
		if (!found) return USB2_TRANSFER;
	} else {
		timing.min_interval = uvc_le32(data + 26);
		timing.max_interval = uvc_le32(data + 30);
		timing.step_interval = uvc_le32(data + 34);
		if (!timing.min_interval || timing.max_interval < timing.min_interval ||
		    timing.default_interval < timing.min_interval ||
		    timing.default_interval > timing.max_interval ||
		    (timing.max_interval != timing.min_interval && !timing.step_interval))
			return USB2_TRANSFER;
	}
	*out = timing;
	return USB2_OK;
}

enum usb2_result
usb2_uvc_interval_advertised(const uint8_t *data, size_t length,
    enum usb2_uvc_format_kind kind, uint32_t interval, int *out)
{
    struct usb2_uvc_frame_timing timing;
    enum usb2_result status;
    int advertised = 0;
    unsigned i;

    if (!out || !interval)
        return USB2_INVALID;
    status = usb2_decode_uvc_frame_timing(data, length, kind, &timing);
    if (status != USB2_OK)
        return status;
    if (timing.discrete_count) {
        for (i = 0; i < timing.discrete_count; i++)
            if (interval == uvc_le32(data + 26 + 4*i)) {
                advertised = 1;
                break;
            }
    } else if (interval >= timing.min_interval &&
        interval <= timing.max_interval) {
        advertised = timing.min_interval == timing.max_interval ||
            (timing.step_interval != 0 &&
             (interval - timing.min_interval) % timing.step_interval == 0);
    }
    *out = advertised;
    return USB2_OK;
}

/* Interpret a class-scoped UAC 1.0 AS General descriptor. The Type I
 * layout alone does not distinguish PCM, PCM8 and IEEE_FLOAT; the
 * explicit AS format tag is the descriptive source for that distinction.
 */
enum usb2_result
usb2_decode_uac_as_general(const uint8_t *data, size_t length,
    struct usb2_uac_as_general *out)
{
	struct usb2_uac_as_general meta = { 0 };

	if (!data || !out || length != USB2_UAC_AS_GENERAL_SIZE)
		return USB2_INVALID;
	if (data[0] != length || data[1] != 0x24U || data[2] != 1)
		return USB2_TRANSFER;
	meta.terminal_link = data[3];
	meta.delay_frames = data[4];
	meta.format_tag = (uint16_t)(data[5] | ((uint16_t)data[6] << 8));
	if (!meta.terminal_link)
		return USB2_TRANSFER;
	switch (meta.format_tag) {
	case 1:
		meta.encoding = USB2_UAC_ENCODING_PCM;
		break;
	case 2:
		meta.encoding = USB2_UAC_ENCODING_PCM8;
		break;
	case 3:
		meta.encoding = USB2_UAC_ENCODING_IEEE_FLOAT;
		break;
	default:
		return USB2_UNSUPPORTED;
	}
	*out = meta;
	return USB2_OK;
}

/* Interpret an already class-scoped UAC 1.0 AudioControl Feature Unit.
 * The narrow one-byte profile preserves the advertised control bitmaps.
 */
enum usb2_result
usb2_decode_uac_feature_metadata(const uint8_t *data, size_t length,
    struct usb2_uac_feature_metadata *out)
{
	struct usb2_uac_feature_metadata meta = { 0 };
	size_t channels, i;

	if (!data || !out || length < 8U)
		return USB2_INVALID;
	if (data[0] != length || data[1] != 0x24U || data[2] != 6U)
		return USB2_TRANSFER;
	if (data[5] != 1U)
		return USB2_UNSUPPORTED;
	if (!data[3] || !data[4])
		return USB2_TRANSFER;
	channels = length - 8U;
	if (channels > USB2_UAC_FEATURE_MAX_CHANNELS)
		return USB2_UNSUPPORTED;
	meta.unit_id = data[3];
	meta.source_id = data[4];
	meta.master_controls = data[6];
	meta.channels = (uint8_t)channels;
	for (i = 0; i < channels; i++)
		meta.channel_controls[i] = data[7U + i];
	meta.feature_string = data[length - 1U];
	*out = meta;
	return USB2_OK;
}

static uint32_t
uac_frequency(const uint8_t *p)
{
	return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16);
}

/* Interpret an already class-scoped UAC 1.0 Type I descriptor. Reject
 * unsupported profiles instead of representing a partial frequency list.
 */
enum usb2_result
usb2_decode_uac_type1_metadata(const uint8_t *data, size_t length,
    struct usb2_uac_type1_metadata *out)
{
	struct usb2_uac_type1_metadata meta = { 0 };
	size_t i;
	uint32_t hz;

	if (!data || !out || length < 8)
		return USB2_INVALID;
	if (data[0] != length || data[1] != 0x24U || data[2] != 2)
		return USB2_TRANSFER;
	if (data[3] != 1)
		return USB2_UNSUPPORTED;
	meta.channels = data[4];
	meta.subframe_bytes = data[5];
	meta.resolution_bits = data[6];
	meta.discrete_count = data[7];
	if (!meta.channels || !meta.subframe_bytes || meta.subframe_bytes > 4 ||
	    !meta.resolution_bits || meta.resolution_bits > 8U * meta.subframe_bytes)
		return USB2_UNSUPPORTED;
	if (meta.discrete_count > USB2_UAC_MAX_DISCRETE_RATES)
		return USB2_UNSUPPORTED;

	if (!meta.discrete_count) {
		if (length != 14)
			return USB2_TRANSFER;
		meta.min_hz = uac_frequency(data + 8);
		meta.max_hz = uac_frequency(data + 11);
		if (!meta.min_hz || meta.max_hz < meta.min_hz)
			return USB2_TRANSFER;
	} else {
		if (length != 8U + 3U * meta.discrete_count)
			return USB2_TRANSFER;
		for (i = 0; i < meta.discrete_count; i++) {
			hz = uac_frequency(data + 8U + 3U * i);
			if (!hz)
				return USB2_TRANSFER;
			meta.discrete_hz[i] = hz;
			if (!i || hz < meta.min_hz)
				meta.min_hz = hz;
			if (hz > meta.max_hz)
				meta.max_hz = hz;
		}
	}
	*out = meta;
	return USB2_OK;
}

enum usb2_result
usb2_uac_rate_advertised(const struct usb2_uac_type1_metadata *meta,
    uint32_t hz, int *advertised)
{
	size_t i;
	int found = 0;

	if (!meta || !advertised || !hz ||
	    meta->discrete_count > USB2_UAC_MAX_DISCRETE_RATES ||
	    !meta->min_hz || meta->max_hz < meta->min_hz)
		return USB2_INVALID;
	if (!meta->discrete_count)
		found = hz >= meta->min_hz && hz <= meta->max_hz;
	else {
		for (i = 0; i < meta->discrete_count; i++)
			if (meta->discrete_hz[i] == hz)
				found = 1;
	}
	*advertised = found;
	return USB2_OK;
}

enum usb2_result
usb2_uac_nominal_geometry(const struct usb2_uac_type1_metadata *meta,
    uint32_t hz, struct usb2_uac_nominal_geometry *out)
{
	struct usb2_uac_nominal_geometry geometry = { 0 };
	enum usb2_result result;
	int advertised;

	if (!meta || !out || !meta->channels || !meta->subframe_bytes ||
	    meta->subframe_bytes > 4 || !meta->resolution_bits ||
	    meta->resolution_bits > 8U * meta->subframe_bytes)
		return USB2_INVALID;
	result = usb2_uac_rate_advertised(meta, hz, &advertised);
	if (result != USB2_OK)
		return result;
	if (!advertised)
		return USB2_UNSUPPORTED;
	geometry.frame_bytes = (uint32_t)meta->channels * meta->subframe_bytes;
	geometry.bytes_per_second = (uint64_t)geometry.frame_bytes * hz;
	*out = geometry;
	return USB2_OK;
}

enum usb2_result
usb2_uac_nominal_bounds(const struct usb2_uac_type1_metadata *meta,
    struct usb2_uac_payload_bounds *out)
{
	struct usb2_uac_nominal_geometry low, high;
	struct usb2_uac_payload_bounds bounds = { 0 };
	enum usb2_result result;

	if (!meta || !out)
		return USB2_INVALID;
	result = usb2_uac_nominal_geometry(meta, meta->min_hz, &low);
	if (result != USB2_OK)
		return result;
	result = usb2_uac_nominal_geometry(meta, meta->max_hz, &high);
	if (result != USB2_OK)
		return result;
	bounds.frame_bytes = low.frame_bytes;
	bounds.min_bytes_per_second = low.bytes_per_second;
	bounds.max_bytes_per_second = high.bytes_per_second;
	*out = bounds;
	return USB2_OK;
}

/* Decode the standard CDC Ethernet networking functional descriptor
 * without dereferencing any device string or applying any network setting.
 */
enum usb2_result
usb2_decode_cdc_ethernet_descriptor(const uint8_t *data, size_t length,
    struct usb2_cdc_ethernet_descriptor *out)
{
	struct usb2_cdc_ethernet_descriptor desc = { 0 };

	if (!data || !out || length != USB2_CDC_ETHERNET_DESCRIPTOR_SIZE)
		return USB2_INVALID;
	if (data[0] != USB2_CDC_ETHERNET_DESCRIPTOR_SIZE ||
	    data[1] != 0x24U || data[2] != 0x0fU)
		return USB2_TRANSFER;

	desc.mac_string = data[3];
	desc.statistics = (uint32_t)data[4] | ((uint32_t)data[5] << 8) |
	    ((uint32_t)data[6] << 16) | ((uint32_t)data[7] << 24);
	desc.max_segment_size = (uint16_t)(data[8] |
	    ((uint16_t)data[9] << 8));
	desc.multicast_filters = (uint16_t)(data[10] |
	    ((uint16_t)data[11] << 8));
	desc.power_filters = data[12];
	if (!desc.mac_string || !desc.max_segment_size)
		return USB2_TRANSFER;
	*out = desc;
	return USB2_OK;
}

/* This narrow lookup covers an Ethernet Control Model communication
 * interface, not the associated data interface or another CDC subclass.
 */
enum usb2_result
usb2_find_cdc_ethernet_descriptor(const uint8_t *data, size_t length,
    unsigned number, unsigned alternate,
    struct usb2_cdc_ethernet_descriptor *out)
{
	struct usb2_cdc_ethernet_descriptor desc;
	size_t first, last, pos;
	int found = 0;
	enum usb2_result result;

	if (!out)
		return USB2_INVALID;
	result = find_interface_span(data, length, number, alternate,
	    &first, &last);
	if (result != USB2_OK)
		return result;
	if (data[first + 5] != 2 || data[first + 6] != 6)
		return USB2_UNSUPPORTED;

	for (pos = first + data[first]; pos < last; pos += data[pos]) {
		if (data[pos + 1] != 0x24U)
			continue;
		if (data[pos] < 3)
			return USB2_TRANSFER;
		if (data[pos + 2] != 0x0fU)
			continue;
		if (found || data[pos] != USB2_CDC_ETHERNET_DESCRIPTOR_SIZE)
			return USB2_TRANSFER;
		result = usb2_decode_cdc_ethernet_descriptor(data + pos,
		    data[pos], &desc);
		if (result != USB2_OK)
			return result;
		found = 1;
	}
	if (!found)
		return USB2_NOT_FOUND;
	*out = desc;
	return USB2_OK;
}

/* Classify the conventional ECM endpoint roles from a complete, stable
 * descriptor snapshot. This does not select or enable an alternate,
 * negotiate a link, or configure the host controller.
 */
static int
cdc_endpoint_kind(const struct usb2_endpoint_descriptor *ep, unsigned type)
{
	return (ep->attributes & 3U) == type && !(ep->address & 0x70U) &&
	    (ep->address & 0x0fU) && (ep->max_packet_size & 0x7ffU);
}

enum usb2_result
usb2_find_cdc_ecm_group(const uint8_t *data, size_t length, unsigned control,
    unsigned control_alt, unsigned data_alt, struct usb2_cdc_ecm_group *out)
{
	struct usb2_cdc_ecm_group group = { 0 };
	struct usb2_interface_descriptor idle;
	struct usb2_endpoint_descriptor ep;
	size_t first, last, pos;
	uint8_t member = 0;
	unsigned union_seen = 0, index, input_count = 0, output_count = 0;
	enum usb2_result result;

	if (!out || data_alt > UINT8_MAX)
		return USB2_INVALID;
	/* Alternate zero is the conventional idle data interface. */
	if (!data_alt)
		return USB2_UNSUPPORTED;
	result = usb2_find_cdc_ethernet_descriptor(data, length, control,
	    control_alt, &group.ethernet);
	if (result != USB2_OK)
		return result;
	result = find_interface_span(data, length, control, control_alt,
	    &first, &last);
	if (result != USB2_OK)
		return result;
	for (pos = first + data[first]; pos < last; pos += data[pos]) {
		if (data[pos + 1] != 0x24U || data[pos] < 3 ||
		    data[pos + 2] != 6)
			continue;
		if (union_seen)
			return USB2_TRANSFER;
		result = decode_cdc_single_union(data + pos, data[pos], control,
		    &member);
		if (result != USB2_OK)
			return result;
		union_seen = 1;
	}
	if (!union_seen)
		return USB2_NOT_FOUND;

	result = usb2_find_interface(data, length, control, control_alt,
	    &group.control);
	if (result != USB2_OK)
		return result;
	result = usb2_find_interface(data, length, member, 0, &idle);
	if (result != USB2_OK)
		return result;
	result = usb2_find_interface(data, length, member, data_alt, &group.data);
	if (result != USB2_OK)
		return result;
	if (group.control.endpoints != 1 || idle.interface_class != 0x0a ||
	    idle.endpoints != 0 || group.data.interface_class != 0x0a ||
	    group.data.endpoints != 2)
		return USB2_UNSUPPORTED;

	result = usb2_find_endpoint(data, length, control, control_alt, 0,
	    &group.notification);
	if (result != USB2_OK)
		return result;
	if (!cdc_endpoint_kind(&group.notification, 3) ||
	    !(group.notification.address & 0x80U) || !group.notification.interval)
		return USB2_UNSUPPORTED;

	for (index = 0; index < group.data.endpoints; index++) {
		result = usb2_find_endpoint(data, length, member, data_alt, index,
		    &ep);
		if (result != USB2_OK)
			return result;
		if (!cdc_endpoint_kind(&ep, 2))
			return USB2_UNSUPPORTED;
		if (ep.address & 0x80U) {
			if (++input_count != 1)
				return USB2_UNSUPPORTED;
			group.bulk_input = ep;
		} else {
			if (++output_count != 1)
				return USB2_UNSUPPORTED;
			group.bulk_output = ep;
		}
	}
	if (input_count != 1 || output_count != 1 ||
	    group.notification.address == group.bulk_input.address)
		return USB2_UNSUPPORTED;
	*out = group;
	return USB2_OK;
}
