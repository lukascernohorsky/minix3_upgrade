/* Fixed boot HID metadata and ordinary host report fixtures. */
#include <assert.h>
#include <stdio.h>
#include "usb2.h"

int main(void)
{
	const uint8_t keyboard_config[] = {
		9, 2, 41, 0, 1, 1, 0, 0x80, 50,
		9, 4, 0, 0, 2, 3, 1, 1, 0,
		9, 0x21, 0x11, 0x01, 0, 1, 0x22, 32, 0,
		7, 5, 0x01, 3, 1, 0, 10,
		7, 5, 0x81, 3, 8, 0, 10
	};
	const uint8_t mouse_config[] = {
		9, 2, 34, 0, 1, 1, 0, 0x80, 25,
		9, 4, 0, 0, 1, 3, 1, 2, 0,
		9, 0x21, 0x11, 0x01, 0, 1, 0x22, 32, 0,
		7, 5, 0x82, 3, 4, 0, 10
	};
	const uint8_t nonboot_config[] = {
		9, 2, 34, 0, 1, 1, 0, 0x80, 25,
		9, 4, 0, 0, 1, 3, 0, 0, 0,
		9, 0x21, 0x11, 0x01, 0, 1, 0x22, 32, 0,
		7, 5, 0x82, 3, 4, 0, 10
	};
	const uint8_t idle_key[USB2_HID_BOOT_KEYBOARD_SIZE] = { 0 };
	const uint8_t held_keys[USB2_HID_BOOT_KEYBOARD_SIZE] =
	    { 0x02, 0, 4, 5, 0, 0, 0, 0 };
	const uint8_t rollover[USB2_HID_BOOT_KEYBOARD_SIZE] =
	    { 0, 0, 1, 1, 1, 1, 1, 1 };
	const uint8_t reordered[USB2_HID_BOOT_KEYBOARD_SIZE] =
	    { 0x02, 0, 5, 0, 4, 5, 0, 0 };
	const uint8_t six_keys[USB2_HID_BOOT_KEYBOARD_SIZE] =
	    { 0, 0, 9, 8, 7, 6, 5, 4 };
	const uint8_t mouse_report[USB2_HID_BOOT_MOUSE_SIZE] = { 1, 7, 244 };
	const uint8_t still_mouse[USB2_HID_BOOT_MOUSE_SIZE] = { 0, 0, 0 };
	const uint8_t horizontal[USB2_HID_BOOT_MOUSE_SIZE] = { 0, 127, 0 };
	const uint8_t vertical[USB2_HID_BOOT_MOUSE_SIZE] = { 0, 0, 129 };
	const uint8_t buttons_only[USB2_HID_BOOT_MOUSE_SIZE] = { 7, 0, 0 };
	struct usb2_hid_boot_candidate candidate = { 0 };
	struct usb2_hid_boot_keyboard keyboard = { 0 };
	struct usb2_hid_boot_key_set keys = { 0 };
	struct usb2_hid_boot_key_difference difference = { 0 };
	struct usb2_hid_boot_key_tracker tracker = { 0 };
	struct usb2_hid_boot_key_update update = { 0 };
	unsigned i;
	struct usb2_hid_boot_mouse mouse = { 0 };
	struct usb2_hid_boot_mouse_metadata motion = { 0 };

	assert(usb2_hid_boot_candidate(keyboard_config, sizeof(keyboard_config),
	    0, 0, &candidate) == USB2_OK);
	assert(candidate.kind == USB2_HID_BOOT_KEYBOARD &&
	    candidate.input.address == 0x81 &&
	    candidate.input.max_packet_size == 8);
	assert(usb2_hid_boot_candidate(mouse_config, sizeof(mouse_config),
	    0, 0, &candidate) == USB2_OK);
	assert(candidate.kind == USB2_HID_BOOT_MOUSE &&
	    candidate.input.address == 0x82 &&
	    candidate.input.max_packet_size == 4);
	assert(usb2_hid_boot_candidate(nonboot_config, sizeof(nonboot_config),
	    0, 0, &candidate) == USB2_UNSUPPORTED);
	assert(candidate.kind == USB2_HID_BOOT_MOUSE);

	assert(usb2_hid_decode_boot_keyboard(idle_key, sizeof(idle_key),
	    &keyboard) == USB2_OK);
	assert(keyboard.modifiers == 0 && keyboard.usages[0] == 0);
	assert(usb2_hid_decode_boot_keyboard(held_keys, sizeof(held_keys),
	    &keyboard) == USB2_OK);
	assert(keyboard.modifiers == 2 && keyboard.usages[0] == 4 &&
	    keyboard.usages[1] == 5 && keyboard.usages[5] == 0);
	assert(usb2_hid_decode_boot_keyboard(rollover, sizeof(rollover),
	    &keyboard) == USB2_TRANSFER);
	assert(keyboard.modifiers == 2 && keyboard.usages[0] == 4);
	assert(usb2_hid_decode_boot_keyboard(idle_key, sizeof(idle_key),
	    &keyboard) == USB2_OK);
	assert(keyboard.modifiers == 0 && keyboard.usages[0] == 0);

	assert(usb2_hid_decode_boot_key_set(held_keys, sizeof(held_keys),
	    &keys) == USB2_OK);
	assert(keys.modifiers == 2 && keys.count == 2 &&
	    keys.usages[0] == 4 && keys.usages[1] == 5);
	assert(usb2_hid_decode_boot_key_set(reordered, sizeof(reordered),
	    &keys) == USB2_OK);
	assert(keys.modifiers == 2 && keys.count == 2 &&
	    keys.usages[0] == 4 && keys.usages[1] == 5);
	for (i = keys.count; i < USB2_HID_BOOT_KEY_SLOTS; i++)
		assert(keys.usages[i] == 0);
	assert(usb2_hid_decode_boot_key_set(six_keys, sizeof(six_keys),
	    &keys) == USB2_OK && keys.count == USB2_HID_BOOT_KEY_SLOTS);
	for (i = 0; i < USB2_HID_BOOT_KEY_SLOTS; i++)
		assert(keys.usages[i] == 4 + i);
	assert(usb2_hid_decode_boot_key_set(rollover, sizeof(rollover),
	    &keys) == USB2_TRANSFER && keys.count == USB2_HID_BOOT_KEY_SLOTS);
	assert(usb2_hid_decode_boot_key_set(idle_key, sizeof(idle_key),
	    &keys) == USB2_OK && keys.count == 0 && keys.modifiers == 0);
    assert(usb2_hid_compare_boot_key_sets(idle_key, sizeof(idle_key),
        held_keys, sizeof(held_keys), &difference) == USB2_OK);
    assert(difference.modifiers_added == 2 && difference.modifiers_removed == 0 &&
        difference.added_count == 2 && difference.removed_count == 0 &&
        difference.added[0] == 4 && difference.added[1] == 5);
    assert(usb2_hid_compare_boot_key_sets(held_keys, sizeof(held_keys),
        reordered, sizeof(reordered), &difference) == USB2_OK);
    assert(!difference.modifiers_added && !difference.modifiers_removed &&
        !difference.added_count && !difference.removed_count);
    assert(usb2_hid_compare_boot_key_sets(held_keys, sizeof(held_keys),
        idle_key, sizeof(idle_key), &difference) == USB2_OK);
    assert(difference.modifiers_removed == 2 && difference.removed_count == 2 &&
        difference.removed[0] == 4 && difference.removed[1] == 5 &&
        !difference.added_count);
    assert(usb2_hid_compare_boot_key_sets(held_keys, sizeof(held_keys),
        six_keys, sizeof(six_keys), &difference) == USB2_OK);
    assert(difference.modifiers_removed == 2 && difference.added_count == 4 &&
        !difference.removed_count);
    for (i = 0; i < difference.added_count; i++)
        assert(difference.added[i] == 6 + i);
    /* A non-complete report must not imply any key transition. */
    assert(usb2_hid_compare_boot_key_sets(held_keys, sizeof(held_keys),
        rollover, sizeof(rollover), &difference) == USB2_TRANSFER);
    assert(difference.added_count == 4 && difference.modifiers_removed == 2);
    /* Transport-facing continuity: first report seeds the full state,
     * then ordinary complete reports provide a descriptive delta. */
    usb2_hid_boot_key_tracker_reset(&tracker);
    assert(usb2_hid_boot_key_tracker_update(&tracker, held_keys,
        sizeof(held_keys), &update) == USB2_OK);
    assert(update.baseline_only && update.current.count == 2 &&
        update.current.modifiers == 2 && !update.difference.added_count);
    assert(usb2_hid_boot_key_tracker_update(&tracker, reordered,
        sizeof(reordered), &update) == USB2_OK);
    assert(!update.baseline_only && !update.difference.added_count &&
        !update.difference.removed_count);
    assert(usb2_hid_boot_key_tracker_update(&tracker, idle_key,
        sizeof(idle_key), &update) == USB2_OK);
    assert(update.difference.removed_count == 2 &&
        update.difference.modifiers_removed == 2 && !update.current.count);
    assert(usb2_hid_boot_key_tracker_update(&tracker, six_keys,
        sizeof(six_keys), &update) == USB2_OK);
    assert(!update.baseline_only && update.difference.added_count == 6);
    /* Rollover is not a release of all keys. Leave the last output
     * unchanged, invalidate the baseline, and resynchronize next time. */
    assert(usb2_hid_boot_key_tracker_update(&tracker, rollover,
        sizeof(rollover), &update) == USB2_TRANSFER);
    assert(!tracker.synchronized && update.difference.added_count == 6);
    assert(usb2_hid_boot_key_tracker_update(&tracker, idle_key,
        sizeof(idle_key), &update) == USB2_OK);
    assert(update.baseline_only && !update.current.count &&
        !update.difference.removed_count);
    assert(usb2_hid_boot_key_tracker_update(&tracker, held_keys,
        sizeof(held_keys)-1, &update) == USB2_INVALID);
    assert(!tracker.synchronized && update.baseline_only);
    assert(usb2_hid_boot_key_tracker_update(&tracker, held_keys,
        sizeof(held_keys), &update) == USB2_OK);
    assert(update.baseline_only && update.current.count == 2);
    assert(usb2_hid_boot_key_tracker_update(&tracker, idle_key,
        sizeof(idle_key), NULL) == USB2_INVALID && tracker.synchronized);
    /* Explicit reset models disconnect or missed transfer continuity. */
    usb2_hid_boot_key_tracker_reset(&tracker);
    assert(!tracker.synchronized);
    assert(usb2_hid_boot_key_tracker_update(&tracker, six_keys,
        sizeof(six_keys), &update) == USB2_OK);
    assert(update.baseline_only && update.current.count == 6 &&
        !update.difference.added_count);
    assert(usb2_hid_boot_key_tracker_update(&tracker, held_keys,
        sizeof(held_keys), &update) == USB2_OK);
    assert(!update.baseline_only && update.difference.removed_count == 4 &&
        update.difference.modifiers_added == 2);
    /* Independent devices must not acquire each other's baseline. */
    {
        struct usb2_hid_boot_key_tracker other = { 0 };
        struct usb2_hid_boot_key_update other_update = { 0 };
        const uint8_t reserved[USB2_HID_BOOT_KEYBOARD_SIZE] =
            { 0, 1, 0, 0, 0, 0, 0, 0 };
        assert(usb2_hid_boot_key_tracker_update(&other, idle_key,
            sizeof(idle_key), &other_update) == USB2_OK);
        assert(other_update.baseline_only && tracker.synchronized);
        assert(usb2_hid_boot_key_tracker_update(&other, reserved,
            sizeof(reserved), &other_update) == USB2_TRANSFER);
        assert(!other.synchronized && tracker.synchronized);
        assert(usb2_hid_boot_key_tracker_update(&tracker, idle_key,
            sizeof(idle_key), &update) == USB2_OK);
        assert(!update.baseline_only && update.difference.removed_count == 2);
    }
    puts("USB2 HID boot keyboard continuity and resynchronization passed");
	assert(usb2_hid_decode_boot_mouse(mouse_report, sizeof(mouse_report),
	    &mouse) == USB2_OK);
	assert(mouse.buttons == 1 && mouse.dx == 7 && mouse.dy == -12);
	assert(usb2_hid_decode_boot_mouse(still_mouse, sizeof(still_mouse),
	    &mouse) == USB2_OK);
	assert(mouse.buttons == 0 && mouse.dx == 0 && mouse.dy == 0);
	assert(usb2_hid_decode_boot_mouse_metadata(mouse_report,
	    sizeof(mouse_report), &motion) == USB2_OK);
	assert(motion.dx == 7 && motion.dy == -12 && motion.buttons == 1 &&
	    motion.buttons_down == 1 &&
	    motion.motion_axes == (USB2_HID_MOUSE_AXIS_X | USB2_HID_MOUSE_AXIS_Y));
	assert(usb2_hid_decode_boot_mouse_metadata(horizontal,
	    sizeof(horizontal), &motion) == USB2_OK);
	assert(motion.dx == 127 && motion.dy == 0 &&
	    motion.motion_axes == USB2_HID_MOUSE_AXIS_X &&
	    motion.buttons_down == 0);
	assert(usb2_hid_decode_boot_mouse_metadata(vertical,
	    sizeof(vertical), &motion) == USB2_OK);
	assert(motion.dx == 0 && motion.dy == -127 &&
	    motion.motion_axes == USB2_HID_MOUSE_AXIS_Y &&
	    motion.buttons_down == 0);
	assert(usb2_hid_decode_boot_mouse_metadata(buttons_only,
	    sizeof(buttons_only), &motion) == USB2_OK);
	assert(motion.buttons == 7 && motion.buttons_down == 3 &&
	    motion.motion_axes == 0);
	assert(usb2_hid_decode_boot_mouse_metadata(still_mouse,
	    sizeof(still_mouse) - 1, &motion) == USB2_INVALID);
	assert(motion.buttons == 7 && motion.buttons_down == 3);
	assert(usb2_hid_decode_boot_mouse_metadata(still_mouse,
	    sizeof(still_mouse), &motion) == USB2_OK);
	assert(motion.buttons == 0 && motion.buttons_down == 0 &&
	    motion.motion_axes == 0);
	puts("USB2 boot HID candidate, report and normalized snapshot metadata passed");
	return 0;
}
