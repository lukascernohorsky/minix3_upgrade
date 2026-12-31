/* Fixed boot HID metadata and ordinary host report fixtures. */
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "usb2.h"

static void
expect_profile_failure(const uint8_t *cfg, size_t length, unsigned number,
    unsigned alternate, enum usb2_speed speed)
{
    struct usb2_hid_boot_profile profile;
    unsigned char before[sizeof(profile)];

    memset(&profile, 0x5a, sizeof(profile));
    memcpy(before, &profile, sizeof(profile));
    assert(usb2_hid_boot_profile(cfg, length, number, alternate, speed,
        &profile) != USB2_OK);
    assert(memcmp(before, &profile, sizeof(profile)) == 0);
}

static void
check_boot_profiles(const uint8_t *keyboard, size_t klen,
    const uint8_t *mouse, size_t mlen, const uint8_t *nonboot, size_t nlen)
{
    const uint8_t protocol0[] = { 0x21, 0x0b, 0, 0, 0, 0, 0, 0 };
    const uint8_t idle0[] = { 0x21, 0x0a, 0, 0, 0, 0, 0, 0 };
    const uint8_t leds0[] = { 0x21, 0x09, 0, 2, 0, 0, 1, 0 };
    const uint8_t zero[USB2_HID_BOOT_SETUP_SIZE] = { 0 };
    /* One extra zero-endpoint interface for a valid composite device. */
    const uint8_t other_interface[] = { 9, 4, 0, 0, 0, 0xff, 0, 0, 0 };
    struct usb2_hid_boot_profile profile;
    uint8_t cfg[41], alt[73], composite[50], led;
    unsigned interval, cases = 0;
    enum usb2_speed speed;

    assert(klen == sizeof(cfg) && mlen == 34 && nlen == 34);
    assert(usb2_hid_boot_profile(keyboard, klen, 0, 0, USB2_SPEED_LOW,
        &profile) == USB2_OK);
    assert(profile.candidate.kind == USB2_HID_BOOT_KEYBOARD &&
        profile.speed == USB2_SPEED_LOW && profile.input_report_length == 8 &&
        profile.input_period_uframes == 80 && profile.output_present &&
        profile.output.address == 1 && profile.output.max_packet_size == 1 &&
        profile.output_period_uframes == 80 && profile.report_descriptor_length == 32);
    assert(profile.keyboard_requests &&
        memcmp(profile.set_protocol, protocol0, sizeof(protocol0)) == 0 &&
        memcmp(profile.set_idle, idle0, sizeof(idle0)) == 0 &&
        memcmp(profile.set_report, leds0, sizeof(leds0)) == 0);
    assert(usb2_hid_boot_profile(mouse, mlen, 0, 0, USB2_SPEED_FULL,
        &profile) == USB2_OK);
    assert(profile.candidate.kind == USB2_HID_BOOT_MOUSE &&
        profile.input_report_length == 3 && !profile.output_present &&
        profile.output_period_uframes == 0 && !profile.keyboard_requests &&
        profile.output.address == 0 &&
        memcmp(profile.set_idle, zero, sizeof(zero)) == 0 &&
        memcmp(profile.set_report, zero, sizeof(zero)) == 0);
    expect_profile_failure(nonboot, nlen, 0, 0, USB2_SPEED_FULL);
    expect_profile_failure(keyboard, klen, 0, 0, USB2_SPEED_NONE);

    memcpy(cfg, keyboard, sizeof(cfg));
    for (speed = USB2_SPEED_LOW; speed <= USB2_SPEED_HIGH; speed++) {
        for (interval = 1; interval <= 255; interval++) {
            cfg[33] = cfg[40] = interval;
            if ((speed == USB2_SPEED_LOW && interval < 10) ||
                (speed == USB2_SPEED_HIGH && interval > 16)) {
                expect_profile_failure(cfg, sizeof(cfg), 0, 0, speed);
            } else {
                uint32_t period = speed == USB2_SPEED_HIGH ?
                    (uint32_t)1 << (interval - 1) : interval * 8U;
                assert(usb2_hid_boot_profile(cfg, sizeof(cfg), 0, 0, speed,
                    &profile) == USB2_OK);
                assert(profile.input_period_uframes == period &&
                    profile.output_period_uframes == period);
            }
            cases++;
        }
    }
    printf("USB2 HID boot profile: %u requested low/full/high cadence cases passed\n",
        cases);

    /* Single-transaction packet limits, adequate fixed input capacity,
     * real optional output endpoint capacity and per-endpoint intervals. */
    memcpy(cfg, keyboard, sizeof(cfg));
    cfg[40] = 0;
    expect_profile_failure(cfg, sizeof(cfg), 0, 0, USB2_SPEED_FULL);
    cfg[40] = 10;
    cfg[38] = 7;
    expect_profile_failure(cfg, sizeof(cfg), 0, 0, USB2_SPEED_LOW);
    cfg[38] = 9;
    expect_profile_failure(cfg, sizeof(cfg), 0, 0, USB2_SPEED_LOW);
    cfg[38] = 64;
    assert(usb2_hid_boot_profile(cfg, sizeof(cfg), 0, 0, USB2_SPEED_FULL,
        &profile) == USB2_OK);
    cfg[38] = 65;
    expect_profile_failure(cfg, sizeof(cfg), 0, 0, USB2_SPEED_FULL);
    expect_profile_failure(cfg, sizeof(cfg), 0, 0, USB2_SPEED_HIGH);
    cfg[38] = 8; cfg[39] = 8; /* additional transaction */
    expect_profile_failure(cfg, sizeof(cfg), 0, 0, USB2_SPEED_HIGH);
    cfg[39] = 0; cfg[31] = 0; /* optional OUT is not usable */
    expect_profile_failure(cfg, sizeof(cfg), 0, 0, USB2_SPEED_FULL);
    cfg[31] = 1; cfg[33] = 1; cfg[40] = 16;
    assert(usb2_hid_boot_profile(cfg, sizeof(cfg), 0, 0, USB2_SPEED_HIGH,
        &profile) == USB2_OK && profile.input_period_uframes == 32768 &&
        profile.output_period_uframes == 1);
    cfg[33] = 17;
    expect_profile_failure(cfg, sizeof(cfg), 0, 0, USB2_SPEED_HIGH);
    /* Complete alternate-zero and alternate-one interface descriptors. */
    memcpy(alt, keyboard, klen);
    memcpy(alt + klen, keyboard + 9, klen - 9);
    alt[2] = sizeof(alt); alt[klen + 3] = 1;
    alt[70] = 0; alt[71] = 4; /* 1024-byte alternate-one INT IN */
    assert(usb2_hid_boot_profile(alt, sizeof(alt), 0, 1, USB2_SPEED_HIGH,
        &profile) == USB2_OK && profile.candidate.input.max_packet_size == 1024);
    alt[70] = 1; /* 1025 exceeds single high-speed packet */
    expect_profile_failure(alt, sizeof(alt), 0, 1, USB2_SPEED_HIGH);
    puts("USB2 HID boot profile: packet capacities, selected alternate and separate OUT interval passed");

    /* A real keyboard with no interrupt OUT still advertises control
     * SET_REPORT for its standard LED output. */
    memcpy(cfg, keyboard, sizeof(cfg));
    memmove(cfg + 27, cfg + 34, 7);
    cfg[2] = 34; cfg[13] = 1;
    assert(usb2_hid_boot_profile(cfg, 34, 0, 0, USB2_SPEED_LOW,
        &profile) == USB2_OK && !profile.output_present && profile.keyboard_requests);
    assert(memcmp(profile.set_report, leds0, sizeof(leds0)) == 0);
    cfg[19] = 0x24; /* missing HID descriptor in otherwise stable span */
    expect_profile_failure(cfg, 34, 0, 0, USB2_SPEED_LOW);
    memcpy(composite, keyboard, 9);
    memcpy(composite + 9, other_interface, sizeof(other_interface));
    memcpy(composite + 18, keyboard + 9, klen - 9);
    composite[2] = sizeof(composite); composite[4] = 2;
    composite[20] = 1;
    assert(usb2_hid_boot_profile(composite, sizeof(composite), 1, 0,
        USB2_SPEED_FULL, &profile) == USB2_OK);
    assert(profile.set_protocol[4] == 1 && profile.set_idle[4] == 1 &&
        profile.set_report[4] == 1 && !profile.set_protocol[5] &&
        !profile.set_idle[5] && !profile.set_report[5]);
    for (unsigned i = 0; i <= USB2_HID_BOOT_LED_MASK; i++) {
        assert(usb2_hid_boot_led_report(i, &led) == USB2_OK && led == i);
    }
    led = 5;
    assert(usb2_hid_boot_led_report(0x20, &led) == USB2_INVALID && led == 5);
    assert(usb2_hid_boot_led_report(0, NULL) == USB2_INVALID);
    puts("USB2 HID boot class request bytes, scoped interface, control LED fallback and 32 LED reports passed");
}

static void
check_mouse_continuity(void)
{
    struct usb2_hid_boot_mouse_tracker tracker;
    struct usb2_hid_boot_mouse_update update;
    unsigned char prior[sizeof(update)];
    uint8_t before[3] = { 0, 1, 255 }, after[3] = { 0, 128, 127 };
    unsigned a, b;

    for (a = 0; a < 8; a++) {
        for (b = 0; b < 8; b++) {
            before[0] = a; after[0] = b;
            usb2_hid_boot_mouse_tracker_reset(&tracker);
            assert(usb2_hid_boot_mouse_tracker_update(&tracker, before, 3,
                &update) == USB2_OK && update.baseline_only &&
                update.current.buttons == a && !update.buttons_added &&
                !update.buttons_removed && update.current.dx == 1 &&
                update.current.dy == -1);
            assert(usb2_hid_boot_mouse_tracker_update(&tracker, after, 3,
                &update) == USB2_OK && !update.baseline_only &&
                update.buttons_added == (b & ~a) &&
                update.buttons_removed == (a & ~b) &&
                update.current.dx == -128 && update.current.dy == 127);
        }
    }
    memcpy(prior, &update, sizeof(update));
    assert(usb2_hid_boot_mouse_tracker_update(&tracker, after, 2,
        &update) == USB2_INVALID && !tracker.synchronized);
    assert(memcmp(prior, &update, sizeof(update)) == 0);
    before[0] = 0;
    assert(usb2_hid_boot_mouse_tracker_update(&tracker, before, 3,
        &update) == USB2_OK && update.baseline_only &&
        !update.buttons_added && !update.buttons_removed);
    usb2_hid_boot_mouse_tracker_reset(&tracker);
    assert(!tracker.synchronized && !tracker.buttons);
    puts("USB2 HID boot mouse continuity: all 64 button pairs, report-local motion and gap reset passed");
}

static void
check_periodic_plans(const uint8_t *keyboard, size_t klen,
    const uint8_t *mouse, size_t mlen)
{
    struct usb2_hid_boot_profile profile;
    struct usb2_hid_periodic_plan plan, saved;
    struct usb2_hid_poll_map map, oldmap;
    unsigned frame, active, expected_mask;
    uint8_t cfg[41];
    uint32_t requested, period, phase, step, frames, mask;
    unsigned interval, cases = 0, map_cases = 0, bit;
    enum usb2_speed speed;

    assert(klen == sizeof(cfg));
    memcpy(cfg, keyboard, klen);
    for (speed = USB2_SPEED_LOW; speed <= USB2_SPEED_HIGH; speed++) {
        for (interval = 1; interval <= 255; interval++) {
            cfg[33] = cfg[40] = interval;
            if ((speed == USB2_SPEED_LOW && interval < 10) ||
                (speed == USB2_SPEED_HIGH && interval > 16))
                continue;
            assert(usb2_hid_boot_profile(cfg, klen, 0, 0, speed,
                &profile) == USB2_OK);
            requested = profile.input_period_uframes;
            if (speed == USB2_SPEED_HIGH && requested > 8192) {
                memset(&plan, 0xa5, sizeof(plan)); saved = plan;
                assert(usb2_hid_boot_poll_plan(&profile, 0, &plan) ==
                    USB2_UNSUPPORTED && !memcmp(&saved, &plan, sizeof(plan)));
                continue;
            }
            if (speed == USB2_SPEED_HIGH) {
                period = requested; step = 1;
            } else {
                period = 8; step = 8;
                while (period * 2 <= requested) period *= 2;
            }
            for (phase = 0; phase < period; phase += step) {
                assert(usb2_hid_boot_poll_plan(&profile, phase, &plan) == USB2_OK);
                assert(plan.controller == (speed == USB2_SPEED_HIGH ?
                    USB2_EHCI : USB2_UHCI));
                assert(plan.report_length == 8 &&
                    plan.endpoint_address == profile.candidate.input.address &&
                    plan.requested_uframes == requested &&
                    plan.scheduled_uframes == period);
                frames = period < 8 ? 1 : period/8;
                assert(plan.frame_stride == frames &&
                    plan.frame_phase == phase/8);
                assert(USB2_HID_PERIODIC_FRAMES % plan.frame_stride == 0);
                mask = 0;
                if (speed == USB2_SPEED_HIGH) {
                    for (bit = 0; bit < 8; bit++)
                        if (period < 8 ? bit % period == phase :
                            bit == phase % 8) mask |= 1U << bit;
                    assert(mask && mask == plan.start_mask);
                } else {
                    assert(!plan.start_mask);
                }
                if (phase == 0 || phase + step == period) {
                    assert(usb2_hid_boot_poll_map(&profile, phase, &map) == USB2_OK);
                    assert(map.plan.scheduled_uframes == period);
                    active = 0;
                    for (frame = 0; frame < USB2_HID_PERIODIC_FRAMES; frame++) {
                        expected_mask = 0;
                        if (speed == USB2_SPEED_HIGH) {
                            for (bit = 0; bit < 8; bit++)
                                if ((8U * frame + bit) % period == phase)
                                    expected_mask |= 1U << bit;
                        } else if ((8U * frame) % period == phase) {
                            expected_mask = 1;
                        }
                        assert(map.frames[frame] == expected_mask);
                        active += expected_mask != 0;
                    }
                    assert(active == USB2_HID_PERIODIC_FRAMES / frames);
                    map_cases++;
                    oldmap = map;
                    assert(usb2_hid_boot_poll_map(&profile, period, &map) == USB2_INVALID);
                    assert(!memcmp(&oldmap, &map, sizeof(map)));
                }
                cases++;
            }
            saved = plan;
            assert(usb2_hid_boot_poll_plan(&profile, period, &plan) ==
                USB2_INVALID && !memcmp(&saved, &plan, sizeof(plan)));
            if (speed != USB2_SPEED_HIGH)
                assert(usb2_hid_boot_poll_plan(&profile, 1, &plan) ==
                    USB2_INVALID && !memcmp(&saved, &plan, sizeof(plan)));
        }
    }
    assert(usb2_hid_boot_profile(mouse, mlen, 0, 0, USB2_SPEED_FULL,
        &profile) == USB2_OK);
    assert(usb2_hid_boot_poll_plan(&profile, 0, &plan) == USB2_OK &&
        plan.report_length == 3 && plan.controller == USB2_UHCI);
    saved = plan;
    profile.input_period_uframes++;
    assert(usb2_hid_boot_poll_plan(&profile, 0, &plan) == USB2_INVALID &&
        !memcmp(&saved, &plan, sizeof(plan)));
    profile.input_period_uframes--;
    profile.candidate.input.address &= 0x7f;
    assert(usb2_hid_boot_poll_plan(&profile, 0, &plan) == USB2_INVALID);
    assert(!memcmp(&saved, &plan, sizeof(plan)));
    assert(usb2_hid_boot_poll_plan(NULL, 0, &plan) == USB2_INVALID);
    assert(usb2_hid_boot_poll_plan(&profile, 0, NULL) == USB2_INVALID);
    printf("USB2 HID periodic plan: %u exact interval/phase combinations, refusal and untouched output passed\n",
        cases);
    printf("USB2 HID full frame maps: %u maps, %u frame memberships passed\n",
        map_cases, map_cases * USB2_HID_PERIODIC_FRAMES);
}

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
	check_boot_profiles(keyboard_config, sizeof(keyboard_config),
	    mouse_config, sizeof(mouse_config), nonboot_config, sizeof(nonboot_config));
	check_mouse_continuity();
	check_periodic_plans(keyboard_config, sizeof(keyboard_config), mouse_config, sizeof(mouse_config));
	return 0;
}
