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

/* USB 2.0 5.7.3/5.7.4: describe only the single-transaction interrupt
 * subset. High-speed default alternate zero is limited to 64 bytes;
 * high bandwidth (additional transactions) is a separate future case.
 */
static enum usb2_result
boot_interrupt_period(const struct usb2_endpoint_descriptor *ep,
    enum usb2_speed speed, unsigned alternate, unsigned payload,
    uint32_t *period)
{
    unsigned limit;
    uint32_t requested;

    if (ep->attributes != USB_ENDPOINT_INTERRUPT ||
        (ep->address & 0x70U) || !(ep->address & 0x0fU) ||
        !ep->interval || (ep->max_packet_size & 0xf800U))
        return USB2_UNSUPPORTED;
    switch (speed) {
    case USB2_SPEED_LOW:
        if (ep->interval < 10)
            return USB2_UNSUPPORTED;
        limit = 8;
        requested = (uint32_t)ep->interval * 8U;
        break;
    case USB2_SPEED_FULL:
        limit = 64;
        requested = (uint32_t)ep->interval * 8U;
        break;
    case USB2_SPEED_HIGH:
        if (ep->interval > 16)
            return USB2_UNSUPPORTED;
        limit = alternate ? 1024 : 64;
        requested = (uint32_t)1 << (ep->interval - 1);
        break;
    default:
        return USB2_INVALID;
    }
    if (ep->max_packet_size < payload || ep->max_packet_size > limit)
        return USB2_UNSUPPORTED;
    *period = requested;
    return USB2_OK;
}

/* Class OUT, interface recipient; all fields are explicit wire octets.
 * The result is a CPU-owned description, not a transfer descriptor. */
static void
boot_setup(uint8_t *setup, uint8_t request, uint16_t value,
    uint8_t interface, uint16_t length)
{
    setup[0] = 0x21;
    setup[1] = request;
    setup[2] = value & 0xffU;
    setup[3] = value >> 8;
    setup[4] = interface;
    setup[5] = 0;
    setup[6] = length & 0xffU;
    setup[7] = length >> 8;
}

enum usb2_result
usb2_hid_boot_profile(const uint8_t *data, size_t length, unsigned number,
    unsigned alternate, enum usb2_speed speed, struct usb2_hid_boot_profile *out)
{
    struct usb2_hid_boot_profile profile = { 0 };
    struct usb2_hid_class_descriptor hid;
    struct usb2_endpoint_descriptor endpoint;
    unsigned i;
    enum usb2_result result;

    if (!out || (speed != USB2_SPEED_LOW && speed != USB2_SPEED_FULL &&
        speed != USB2_SPEED_HIGH))
        return USB2_INVALID;
    result = usb2_hid_boot_candidate(data, length, number, alternate,
        &profile.candidate);
    if (result != USB2_OK)
        return result;
    result = usb2_find_hid_class_descriptor(data, length, number, alternate,
        &hid);
    if (result != USB2_OK)
        return result;
    profile.speed = speed;
    profile.report_descriptor_length = hid.report_length;
    profile.input_report_length = profile.candidate.kind ==
        USB2_HID_BOOT_KEYBOARD ? USB2_HID_BOOT_KEYBOARD_SIZE :
        USB2_HID_BOOT_MOUSE_SIZE;
    result = boot_interrupt_period(&profile.candidate.input, speed,
        alternate, profile.input_report_length, &profile.input_period_uframes);
    if (result != USB2_OK)
        return result;

    for (i = 0; i < profile.candidate.interface.endpoints; i++) {
        result = usb2_find_endpoint(data, length, number, alternate, i,
            &endpoint);
        if (result != USB2_OK)
            return result;
        if (endpoint.address & 0x80U)
            continue;
        /* One optional OUT endpoint, kept descriptive even for a mouse. */
        if (profile.output_present)
            return USB2_UNSUPPORTED;
        result = boot_interrupt_period(&endpoint, speed, alternate, 1,
            &profile.output_period_uframes);
        if (result != USB2_OK)
            return result;
        profile.output_present = 1;
        profile.output = endpoint;
    }

    boot_setup(profile.set_protocol, 0x0b, 0, profile.candidate.interface.number,
        0); /* SET_PROTOCOL, boot=0 */
    if (profile.candidate.kind == USB2_HID_BOOT_KEYBOARD) {
        profile.keyboard_requests = 1;
        /* SET_IDLE, duration zero (only changes), report ID zero. */
        boot_setup(profile.set_idle, 0x0a, 0, profile.candidate.interface.number,
            0);
        /* SET_REPORT, output type=2, report ID zero, one byte. */
        boot_setup(profile.set_report, 0x09, 0x0200,
            profile.candidate.interface.number, 1);
    }
    *out = profile;
    return USB2_OK;
}

enum usb2_result
usb2_hid_boot_led_report(unsigned leds, uint8_t *out)
{
    if (!out || (leds & ~USB2_HID_BOOT_LED_MASK))
        return USB2_INVALID;
    *out = (uint8_t)leds;
    return USB2_OK;
}

void
usb2_hid_boot_mouse_tracker_reset(struct usb2_hid_boot_mouse_tracker *tracker)
{
    const struct usb2_hid_boot_mouse_tracker empty = { 0 };

    if (tracker)
        *tracker = empty;
}

enum usb2_result
usb2_hid_boot_mouse_tracker_update(struct usb2_hid_boot_mouse_tracker *tracker,
    const uint8_t *data, size_t length, struct usb2_hid_boot_mouse_update *out)
{
    struct usb2_hid_boot_mouse_update update = { 0 };
    enum usb2_result result;

    if (!tracker || !out)
        return USB2_INVALID;
    result = usb2_hid_decode_boot_mouse_metadata(data, length, &update.current);
    if (result != USB2_OK) {
        usb2_hid_boot_mouse_tracker_reset(tracker);
        return result;
    }
    if (tracker->synchronized) {
        update.buttons_added = update.current.buttons & (uint8_t)~tracker->buttons;
        update.buttons_removed = tracker->buttons & (uint8_t)~update.current.buttons;
    } else {
        update.baseline_only = 1;
    }
    tracker->synchronized = 1;
    tracker->buttons = update.current.buttons;
    *out = update;
    return USB2_OK;
}

enum usb2_result
usb2_hid_boot_poll_plan(const struct usb2_hid_boot_profile *profile,
    uint32_t phase, struct usb2_hid_periodic_plan *out)
{
    struct usb2_hid_periodic_plan plan = { 0 };
    const struct usb2_endpoint_descriptor *ep;
    unsigned expected, frames, stride, bit;
    enum usb2_result result;

    if (!profile || !out)
        return USB2_INVALID;
    switch (profile->candidate.kind) {
    case USB2_HID_BOOT_KEYBOARD:
        expected = USB2_HID_BOOT_KEYBOARD_SIZE;
        break;
    case USB2_HID_BOOT_MOUSE:
        expected = USB2_HID_BOOT_MOUSE_SIZE;
        break;
    default:
        return USB2_INVALID;
    }
    ep = &profile->candidate.input;
    if (!(ep->address & 0x80U) || profile->input_report_length != expected ||
        profile->candidate.interface.interface_class != USB_CLASS_HID ||
        profile->candidate.interface.interface_subclass != USB_HID_BOOT_SUBCLASS ||
        profile->candidate.interface.interface_protocol !=
            (profile->candidate.kind == USB2_HID_BOOT_KEYBOARD ?
            USB_HID_KEYBOARD_PROTOCOL : USB_HID_MOUSE_PROTOCOL))
        return USB2_INVALID;
    result = boot_interrupt_period(ep, profile->speed,
        profile->candidate.interface.alternate, expected,
        &plan.requested_uframes);
    if (result != USB2_OK)
        return result;
    if (plan.requested_uframes != profile->input_period_uframes)
        return USB2_INVALID;
    plan.report_length = expected;
    plan.endpoint_address = ep->address;

    if (profile->speed == USB2_SPEED_HIGH) {
        plan.controller = USB2_EHCI;
        plan.scheduled_uframes = plan.requested_uframes;
        /* Do not silently shorten a high-speed request which does not
         * fit one full periodic-list revolution. */
        if (plan.scheduled_uframes > USB2_HID_PERIODIC_FRAMES * 8U)
            return USB2_UNSUPPORTED;
        if (phase >= plan.scheduled_uframes)
            return USB2_INVALID;
        if (plan.scheduled_uframes < 8U) {
            plan.frame_stride = 1;
            for (bit = phase; bit < 8U; bit += plan.scheduled_uframes)
                plan.start_mask |= (uint8_t)(1U << bit);
        } else {
            plan.frame_stride = plan.scheduled_uframes / 8U;
            plan.frame_phase = phase / 8U;
            plan.start_mask = (uint8_t)(1U << (phase % 8U));
        }
    } else {
        /* Direct companion UHCI uses whole frames. Choose a repeating
         * power-of-two cadence at least as frequent as requested. */
        plan.controller = USB2_UHCI;
        frames = plan.requested_uframes / 8U;
        for (stride = 1; stride <= frames / 2U; stride *= 2U)
            ;
        plan.scheduled_uframes = stride * 8U;
        if (phase >= plan.scheduled_uframes || phase % 8U)
            return USB2_INVALID;
        plan.frame_stride = stride;
        plan.frame_phase = phase / 8U;
    }
    *out = plan;
    return USB2_OK;
}

enum usb2_result
usb2_hid_boot_poll_map(const struct usb2_hid_boot_profile *profile,
    uint32_t phase, struct usb2_hid_poll_map *out)
{
    struct usb2_hid_periodic_plan plan;
    enum usb2_result result;
    unsigned frame;
    uint8_t mask;

    if (!out)
        return USB2_INVALID;
    /* Validate the actual profile and phase before changing any output. */
    result = usb2_hid_boot_poll_plan(profile, phase, &plan);
    if (result != USB2_OK)
        return result;
    mask = plan.controller == USB2_EHCI ? plan.start_mask : 1;
    out->plan = plan;
    for (frame = 0; frame < USB2_HID_PERIODIC_FRAMES; frame++)
        out->frames[frame] = frame % plan.frame_stride == plan.frame_phase ?
            mask : 0;
    return USB2_OK;
}
