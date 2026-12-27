/*
 * Execute the actual pckbd interrupt entry and event routing with the i8042
 * port reads and MINIX inputdriver event sink replaced by inert fixtures.
 * No host input device, kernel call, or guest execution.
 */
#include <assert.h>
#include <stdlib.h>
#include <string.h>
#define main pckbd_service_main
#include "pckbd.c"
#undef main

struct observed {
	int mouse;
	unsigned short page, code;
	int value, flags;
};
static struct observed events[16];
static unsigned event_count;
static unsigned status, data;
static int status_error, data_error, output_error;
static unsigned output_count, status_reads, fail_status_at;

int
sys_inb(int port, u32_t *value)
{
	if (port == KB_STATUS) {
		status_reads++;
		if (status_error || status_reads == fail_status_at)
			return 5;
		*value = status;
	} else {
		assert(port == KEYBD);
		if (data_error)
			return 5;
		*value = data;
		status = 0;
	}
	return OK;
}
int
sys_outb(int port, int value)
{
	assert(port == KEYBD);
	assert(value == LED_CODE || value == LED_CAPS_LOCK);
	output_count++;
	return output_error ? 5 : OK;
}
void
inputdriver_send_event(int mouse, unsigned short page, unsigned short code,
    int value, int flags)
{
	assert(event_count < sizeof(events) / sizeof(events[0]));
	events[event_count++] = (struct observed){ mouse, page, code, value, flags };
}
void micro_delay(unsigned usecs) { (void)usecs; }
void set_timer(minix_timer_t *timer, unsigned when, void (*fn)(int), int arg)
{ (void)timer; (void)when; (void)fn; (void)arg; }
unsigned sys_hz(void) { return 100; }

static void
deliver(unsigned s, unsigned b)
{
	status = s;
	data = b;
	pckbd_intr(0);
}
static void
aux(unsigned b)
{
	deliver(KB_OUT_FULL | KB_AUX_BYTE, b);
}
static void
keyboard(unsigned b)
{
	deliver(KB_OUT_FULL, b);
}
static void
event(unsigned index, int mouse, unsigned short page, unsigned short code,
    int value, int flags)
{
	assert(index < event_count);
	assert(events[index].mouse == mouse && events[index].page == page &&
	    events[index].code == code && events[index].value == value &&
	    events[index].flags == flags);
}

int main(void)
{
	/* A valid negative ninth bit with zero lower octet was lost by the
	 * old pckbd code, because it tested the lower octet first. */
	aux(0x38); aux(0); aux(0);
	assert(event_count == 2);
	event(0, 1, INPUT_PAGE_GD, INPUT_GD_X, -256, INPUT_FLAG_REL);
	event(1, 1, INPUT_PAGE_GD, INPUT_GD_Y, -256, INPUT_FLAG_REL);
	puts("PASS: IRQ emits both -256 movements");

	event_count = 0;
	aux(0x49); aux(0xff); aux(8);
	assert(event_count == 2);
	event(0, 1, INPUT_PAGE_BUTTON, INPUT_BUTTON_1, 1, 0);
	event(1, 1, INPUT_PAGE_GD, INPUT_GD_Y, 8, INPUT_FLAG_REL);
	puts("PASS: IRQ drops only overflowed X and keeps button/movement");

	event_count = 0;
	kbdout.expect_ack = 1;
	aux(8); aux(0xfa);
	assert(kbdout.expect_ack == 1 && event_count == 0);
	keyboard(KB_ACK);
	assert(kbdout.expect_ack == 0 && event_count == 0);
	aux(1);
	assert(event_count == 3);
	event(0, 1, INPUT_PAGE_BUTTON, INPUT_BUTTON_1, 0, 0);
	event(1, 1, INPUT_PAGE_GD, INPUT_GD_X, 250, INPUT_FLAG_REL);
	event(2, 1, INPUT_PAGE_GD, INPUT_GD_Y, 1, INPUT_FLAG_REL);
	puts("PASS: interleaved mouse 0xfa is not the keyboard LED ACK");

	event_count = 0;
	aux(8); aux(4);
	deliver(KB_OUT_FULL | KB_AUX_BYTE | 0x80, 5);
	assert(event_count == 0);
	aux(1); aux(8); aux(3); aux(2);
	assert(event_count == 2);
	event(0, 1, INPUT_PAGE_GD, INPUT_GD_X, 3, INPUT_FLAG_REL);
	event(1, 1, INPUT_PAGE_GD, INPUT_GD_Y, 2, INPUT_FLAG_REL);
	puts("PASS: parity-corrupted mouse packet discarded and resynchronized");

	event_count = 0;
	keyboard(SCAN_EXT0);
	aux(8); aux(1);
	deliver(KB_OUT_FULL | 0x40, 0x1e);
	assert(event_count == 0);
	aux(2);
	keyboard(0x1e);
	keyboard(0x9e);
	assert(event_count == 4);
	event(0, 1, INPUT_PAGE_GD, INPUT_GD_X, 1, INPUT_FLAG_REL);
	event(1, 1, INPUT_PAGE_GD, INPUT_GD_Y, 2, INPUT_FLAG_REL);
	event(2, 0, INPUT_PAGE_KEY, INPUT_KEY_A, INPUT_PRESS, 0);
	event(3, 0, INPUT_PAGE_KEY, INPUT_KEY_A, INPUT_RELEASE, 0);
	puts("PASS: keyboard timeout resets keyboard prefix only; mouse frame survives");

	event_count = 0;
	aux(8); aux(7);
	data_error = 1;
	deliver(KB_OUT_FULL | KB_AUX_BYTE, 9);
	data_error = 0;
	aux(1); aux(8); aux(2); aux(0);
	assert(event_count == 1);
	event(0, 1, INPUT_PAGE_GD, INPUT_GD_X, 2, INPUT_FLAG_REL);
	puts("PASS: failed data-port read clears only affected partial frame");

	event_count = 0;
	aux(8); aux(4);
	keyboard(SCAN_EXT0);
	status_error = 1;
	deliver(KB_OUT_FULL, 1);
	status_error = 0;
	aux(1); aux(8); aux(0); aux(2);
	keyboard(0x1e);
	assert(event_count == 2);
	event(0, 1, INPUT_PAGE_GD, INPUT_GD_Y, 2, INPUT_FLAG_REL);
	event(1, 0, INPUT_PAGE_KEY, INPUT_KEY_A, INPUT_PRESS, 0);
	puts("PASS: failed controller-status read resets both partial streams");

	/* Errors cannot consume a queued LED command or set expect_ack without
	 * a successful write. Retry on the next empty-buffer poll. */
	status = 0;
	status_error = 1;
	set_leds(LED_CAPS_LOCK);
	assert(output_count == 0 && kbdout.offset == 0 &&
	    kbdout.avail == 2 && !kbdout.expect_ack);
	status_error = 0;
	/* On an empty-buffer poll, the initial read and first send check
	 * succeed, but the second send status check must also be checked. */
	fail_status_at = status_reads + 3;
	deliver(0, 0);
	assert(output_count == 0 && kbdout.offset == 0 &&
	    kbdout.avail == 2 && !kbdout.expect_ack);
	fail_status_at = 0;
	output_error = 1;
	deliver(0, 0);
	assert(output_count == 1 && kbdout.offset == 0 &&
	    kbdout.avail == 2 && !kbdout.expect_ack);
	output_error = 0;
	deliver(0, 0);
	assert(output_count == 2 && kbdout.offset == 1 &&
	    kbdout.avail == 1 && kbdout.expect_ack);
	keyboard(KB_ACK);
	assert(output_count == 3 && kbdout.offset == 2 &&
	    kbdout.avail == 0 && kbdout.expect_ack);
	keyboard(KB_ACK);
	assert(!kbdout.expect_ack);
	puts("PASS: keyboard LED command stays queued on read/write failure and retries");

	return 0;
}
