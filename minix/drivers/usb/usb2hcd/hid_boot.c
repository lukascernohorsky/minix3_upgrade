/*
 * USB HID fixed boot-protocol metadata and report decoding.
 * Independently implemented; class/subclass/protocol values agree
 * with NetBSD usb.h. No HID event injection or hardware I/O.
 */
#include "usb2.h"

#define USB_CLASS_HID 3U
#define USB_HID_BOOT_SUBCLASS 1U
#define USB_HID_KEYBOARD_PROTOCOL 1U
#define USB_HID_MOUSE_PROTOCOL 2U
#define USB_ENDPOINT_INTERRUPT 3U

enum usb2_result
usb2_hid_boot_candidate(const uint8_t *data, size_t length, unsigned number,
    unsigned alternate, struct usb2_hid_boot_candidate *out)
{
	struct usb2_hid_boot_candidate candidate = { 0 };
	struct usb2_endpoint_descriptor endpoint;
	unsigned index, report_size, input_count = 0;
	enum usb2_result result;

	if (!out)
		return USB2_INVALID;
	result = usb2_find_interface(data, length, number, alternate,
	    &candidate.interface);
	if (result != USB2_OK)
		return result;
	if (candidate.interface.interface_class != USB_CLASS_HID ||
	    candidate.interface.interface_subclass != USB_HID_BOOT_SUBCLASS ||
	    candidate.interface.endpoints < 1 ||
	    candidate.interface.endpoints > 2)
		return USB2_UNSUPPORTED;

	switch (candidate.interface.interface_protocol) {
	case USB_HID_KEYBOARD_PROTOCOL:
		candidate.kind = USB2_HID_BOOT_KEYBOARD;
		report_size = USB2_HID_BOOT_KEYBOARD_SIZE;
		break;
	case USB_HID_MOUSE_PROTOCOL:
		candidate.kind = USB2_HID_BOOT_MOUSE;
		report_size = USB2_HID_BOOT_MOUSE_SIZE;
		break;
	default:
		return USB2_UNSUPPORTED;
	}

	/* A boot HID interface needs one interrupt IN endpoint and may
	 * advertise an interrupt OUT endpoint. Do not select among several
	 * ambiguous input endpoints. Actual speed/interval and protocol
	 * negotiation remain the future transport's responsibility.
	 */
	for (index = 0; index < candidate.interface.endpoints; index++) {
		result = usb2_find_endpoint(data, length, number, alternate,
		    index, &endpoint);
		if (result != USB2_OK)
			return result;
		if ((endpoint.attributes & 3U) != USB_ENDPOINT_INTERRUPT ||
		    (endpoint.address & 0x70U) || !(endpoint.address & 0x0fU) ||
		    endpoint.interval == 0)
			return USB2_UNSUPPORTED;
		if (!(endpoint.address & 0x80U))
			continue;
		if (++input_count != 1 ||
		    (endpoint.max_packet_size & 0x7ffU) < report_size)
			return USB2_UNSUPPORTED;
		candidate.input = endpoint;
	}
	if (input_count != 1)
		return USB2_UNSUPPORTED;

	*out = candidate;
	return USB2_OK;
}

enum usb2_result
usb2_hid_decode_boot_keyboard(const uint8_t *data, size_t length,
    struct usb2_hid_boot_keyboard *out)
{
	struct usb2_hid_boot_keyboard report = { 0 };
	unsigned i;

	if (!data || !out || length != USB2_HID_BOOT_KEYBOARD_SIZE)
		return USB2_INVALID;
	if (data[1] != 0)
		return USB2_TRANSFER;

	report.modifiers = data[0];
	for (i = 0; i < USB2_HID_BOOT_KEY_SLOTS; i++) {
		uint8_t usage = data[i + 2];
		/* HID keyboard error/status usages are not ordinary key
		 * positions; do not publish a partial state.
		 */
		if (usage >= 1 && usage <= 3)
			return USB2_TRANSFER;
		report.usages[i] = usage;
	}
	*out = report;
	return USB2_OK;
}

enum usb2_result
usb2_hid_decode_boot_key_set(const uint8_t *data, size_t length,
    struct usb2_hid_boot_key_set *out)
{
	struct usb2_hid_boot_keyboard report;
	struct usb2_hid_boot_key_set set = { 0 };
	unsigned i, pos, cursor;
	uint8_t usage;
	enum usb2_result result;

	if (!out)
		return USB2_INVALID;
	result = usb2_hid_decode_boot_keyboard(data, length, &report);
	if (result != USB2_OK)
		return result;

	set.modifiers = report.modifiers;
	for (i = 0; i < USB2_HID_BOOT_KEY_SLOTS; i++) {
		usage = report.usages[i];
		if (!usage)
			continue;

		for (pos = 0; pos < set.count && set.usages[pos] < usage; pos++)
			;
		if (pos < set.count && set.usages[pos] == usage)
			continue;
		if (set.count >= USB2_HID_BOOT_KEY_SLOTS)
			return USB2_TRANSFER;
		for (cursor = set.count; cursor > pos; cursor--)
			set.usages[cursor] = set.usages[cursor - 1];
		set.usages[pos] = usage;
		set.count++;
	}
	*out = set;
	return USB2_OK;
}

enum usb2_result
usb2_hid_compare_boot_key_sets(const uint8_t *first, size_t first_len,
    const uint8_t *second, size_t second_len,
    struct usb2_hid_boot_key_difference *out)
{
    struct usb2_hid_boot_key_set before, after;
    struct usb2_hid_boot_key_difference difference = { 0 };
    unsigned i = 0, j = 0;
    enum usb2_result result;

    if (!out)
        return USB2_INVALID;
    result = usb2_hid_decode_boot_key_set(first, first_len, &before);
    if (result != USB2_OK)
        return result;
    result = usb2_hid_decode_boot_key_set(second, second_len, &after);
    if (result != USB2_OK)
        return result;
    difference.modifiers_added = after.modifiers & (uint8_t)~before.modifiers;
    difference.modifiers_removed = before.modifiers & (uint8_t)~after.modifiers;
    /* Both snapshots are sorted, unique and limited to six usages. */
    while (i < before.count || j < after.count) {
        if (j == after.count ||
            (i < before.count && before.usages[i] < after.usages[j])) {
            difference.removed[difference.removed_count++] = before.usages[i++];
        } else if (i == before.count || after.usages[j] < before.usages[i]) {
            difference.added[difference.added_count++] = after.usages[j++];
        } else {
            i++;
            j++;
        }
    }
    *out = difference;
    return USB2_OK;
}

void
usb2_hid_boot_key_tracker_reset(struct usb2_hid_boot_key_tracker *tracker)
{
    const struct usb2_hid_boot_key_tracker empty = { 0 };

    if (tracker)
        *tracker = empty;
}

enum usb2_result
usb2_hid_boot_key_tracker_update(struct usb2_hid_boot_key_tracker *tracker,
    const uint8_t *data, size_t length, struct usb2_hid_boot_key_update *out)
{
    struct usb2_hid_boot_key_update update = { 0 };
    enum usb2_result result;
    unsigned i;

    if (!tracker || !out)
        return USB2_INVALID;
    result = usb2_hid_decode_boot_key_set(data, length, &update.current);
    if (result != USB2_OK) {
        /* No complete snapshot: later input cannot establish which
         * transitions happened during this gap. */
        usb2_hid_boot_key_tracker_reset(tracker);
        return result;
    }
    if (tracker->synchronized) {
        result = usb2_hid_compare_boot_key_sets(tracker->report,
            sizeof(tracker->report), data, length, &update.difference);
        if (result != USB2_OK) {
            usb2_hid_boot_key_tracker_reset(tracker);
            return result;
        }
    } else {
        update.baseline_only = 1;
    }
    for (i = 0; i < sizeof(tracker->report); i++)
        tracker->report[i] = data[i];
    tracker->synchronized = 1;
    *out = update;
    return USB2_OK;
}

static int16_t
signed_byte(uint8_t v)
{
	/* Decode signed wire representation without a narrowing signed cast. */
	return v < 128 ? (int16_t)v : (int16_t)v - 256;
}

enum usb2_result
usb2_hid_decode_boot_mouse(const uint8_t *data, size_t length,
    struct usb2_hid_boot_mouse *out)
{
	struct usb2_hid_boot_mouse report = { 0 };

	if (!data || !out || length != USB2_HID_BOOT_MOUSE_SIZE)
		return USB2_INVALID;
	report.buttons = data[0] & 7U;
	report.dx = signed_byte(data[1]);
	report.dy = signed_byte(data[2]);
	*out = report;
	return USB2_OK;
}

enum usb2_result
usb2_hid_decode_boot_mouse_metadata(const uint8_t *data, size_t length,
    struct usb2_hid_boot_mouse_metadata *out)
{
	struct usb2_hid_boot_mouse report;
	struct usb2_hid_boot_mouse_metadata metadata = { 0 };
	unsigned i;
	enum usb2_result result;

	if (!out)
		return USB2_INVALID;
	result = usb2_hid_decode_boot_mouse(data, length, &report);
	if (result != USB2_OK)
		return result;

	metadata.dx = report.dx;
	metadata.dy = report.dy;
	metadata.buttons = report.buttons;
	for (i = 0; i < 3; i++)
		if (report.buttons & (1U << i))
			metadata.buttons_down++;
	if (report.dx != 0)
		metadata.motion_axes |= USB2_HID_MOUSE_AXIS_X;
	if (report.dy != 0)
		metadata.motion_axes |= USB2_HID_MOUSE_AXIS_Y;
	*out = metadata;
	return USB2_OK;
}
