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
static struct observed events[128];
static unsigned event_count;
static unsigned status, data;
struct fixture_byte { unsigned status, data; };
static struct fixture_byte input_bytes[128];
static unsigned input_pos, input_count, input_timer_count;
static int status_error, data_error, output_error;
static unsigned output_count, status_reads, fail_status_at;
static unsigned last_keyboard_output;
static unsigned fail_output_at, timer_count, irq_count;
static int controller_mode;
static unsigned controller_ccb, controller_command, aux_commands;
static unsigned aux_irq_count;
static void (*timer_callback)(int);
static int timer_arg;
static void (*input_callback)(int);
static int input_timer_arg;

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
		if (input_pos < input_count) {
			status = input_bytes[input_pos].status;
			data = input_bytes[input_pos++].data;
		}
	}
	return OK;
}
int
sys_outb(int port, int value)
{
	output_count++;
	if (controller_mode) {
		assert(port == KB_COMMAND || port == KEYBD);
		if (output_error || output_count == fail_output_at)
			return 5;
		if (port == KB_COMMAND) {
			controller_command = 0;
			switch (value) {
			case KBC_DI_KBD: controller_ccb |= 0x10; break;
			case KBC_EN_KBD: controller_ccb &= ~0x10; break;
			case KBC_DI_AUX:
				if (controller_mode != 1)
					controller_ccb |= KBC_CCB_AUX_DI;
				break;
			case KBC_EN_AUX:
				if (controller_mode != 1 && controller_mode != 3)
					controller_ccb &= ~KBC_CCB_AUX_DI;
				break;
			case KBC_RD_RAM_CCB:
				status = KB_OUT_FULL; data = controller_ccb; break;
			case 0xAA:
				/* Simulate reset of the controller's configuration. */
				controller_ccb = 0;
				status = KB_OUT_FULL; data = 0x55; break;
			case KBC_TEST_AUX:
				status = KB_OUT_FULL;
				data = controller_mode == 4 ? 1 : 0;
				break;
			case KBC_WR_RAM_CCB: case KBC_WRITE_AUX:
				controller_command = value; break;
			default: assert(0);
			}
		} else if (controller_command == KBC_WR_RAM_CCB) {
			controller_ccb = value;
			controller_command = 0;
		} else if (controller_command == KBC_WRITE_AUX) {
			assert(value == KBC_AUX_DEFAULTS || value == KBC_AUX_REPORT);
			aux_commands++;
			controller_command = 0;
			/* One absent device, one non-ACK, one wrong-source ACK. */
			if (controller_mode == 5) status = 0;
			else {
				data = controller_mode == 6 ? 0xfe : KB_ACK;
				status = KB_OUT_FULL |
				    (controller_mode == 7 ? 0 : KB_AUX_BYTE);
			}
		}
	} else {
		assert(port == KEYBD);
		assert(value == LED_CODE || value == LED_CAPS_LOCK || value == LED_NUM_LOCK);
		last_keyboard_output = (unsigned)value;
	}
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
{
	if (timer == &tmr_input) {
		assert(when == 1);
		input_timer_count++;
		input_callback = fn; input_timer_arg = arg;
		return;
	}
	assert(timer == &tmr_kbd_wd && when == 100);
	timer_count++;
	timer_callback = fn;
	timer_arg = arg;
}
unsigned sys_hz(void) { return 100; }

int sys_irqsetpolicy(int irq, int policy, int *hook)
{
	assert(controller_mode &&
	    (irq == KEYBOARD_IRQ || irq == KBD_AUX_IRQ) &&
	    policy == IRQ_REENABLE && *hook == irq);
	irq_count++;
	if (irq == KBD_AUX_IRQ) aux_irq_count++;
	return OK;
}
int sys_irqenable(int *hook)
{
	assert(controller_mode && (*hook == KEYBOARD_IRQ || *hook == KBD_AUX_IRQ));
	return OK;
}
void panic(const char *fmt, ...) { (void)fmt; abort(); }

static void
timer_fire(void)
{
	void (*callback)(int) = timer_callback;
	int arg = timer_arg;
	assert(callback == kbd_watchdog && kbd_watchdog_set);
	timer_callback = NULL;
	callback(arg);
}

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

static void
load_burst(const struct fixture_byte *bytes, unsigned count)
{
	assert(count && count <= sizeof(input_bytes)/sizeof(input_bytes[0]));
	assert(input_pos == input_count);
	memcpy(input_bytes, bytes, count * sizeof(*bytes));
	input_count = count;
	input_pos = 1;
	status = bytes[0].status;
	data = bytes[0].data;
	pckbd_intr(0);
}

static void
input_timer_fire(void)
{
	void (*callback)(int) = input_callback;
	int arg = input_timer_arg;
	assert(callback == pckbd_drain_timer && input_timer_set);
	input_callback = NULL;
	callback(arg);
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
	if (input_timer_set) input_timer_fire();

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
	if (input_timer_set) input_timer_fire();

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

	assert(kbd_watchdog_set && timer_callback == kbd_watchdog);
	timer_fire();
	assert(!kbd_watchdog_set && timer_callback == NULL);
	puts("PASS: watchdog stops after the final LED ACK");

	/* Busy but otherwise functioning controller: one timer retry makes
	 * progress without any keyboard IRQ. */
	status = KB_IN_FULL;
	output_count = 0;
	timer_count = 0;
	set_leds(LED_CAPS_LOCK);
	assert(output_count == 0 && kbdout.avail == 2 &&
	    !kbdout.expect_ack && kbd_watchdog_set && timer_count > 0);
	status = 0;
	timer_fire();
	assert(output_count == 1 && kbdout.avail == 1 && kbdout.expect_ack);
	keyboard(KB_ACK);
	assert(output_count == 2 && kbdout.avail == 0 && kbdout.expect_ack);
	timer_count = 0;
	timer_fire();
	assert(output_count == 2 && kbdout.expect_ack && kbd_watchdog_set &&
	    timer_count > 0);
	keyboard(KB_ACK);
	timer_fire();
	assert(!kbd_watchdog_set && !kbdout.expect_ack);
	puts("PASS: watchdog retries only unsent data and monitors final pending ACK");

	/* Rapid LED updates before command ACK replace only the unsent
	 * parameter. After that parameter is sent, RESEND must still resend
	 * the exact original byte while later desired states coalesce. */
	output_count = 0;
	set_leds(LED_CAPS_LOCK);
	assert(output_count == 1 && kbdout.expect_ack &&
	    last_keyboard_output == LED_CODE);
	for (unsigned n = 0; n < KBD_OUT_BUFSZ * 4; n++)
		set_leds(n % 2 ? LED_NUM_LOCK : LED_CAPS_LOCK);
	keyboard(KB_ACK);
	assert(output_count == 2 && last_keyboard_output == LED_NUM_LOCK &&
	    kbdout.expect_ack && !kbdout.avail);
	for (unsigned n = 0; n < KBD_OUT_BUFSZ * 4; n++)
		set_leds(n % 2 ? LED_CAPS_LOCK : LED_NUM_LOCK);
	/* New desired state cannot change the outstanding data byte. */
	keyboard(KB_RESEND);
	assert(output_count == 3 && last_keyboard_output == LED_NUM_LOCK &&
	    kbdout.expect_ack && kbdout.avail == 2);
	keyboard(KB_ACK);
	assert(output_count == 4 && last_keyboard_output == LED_CODE);
	keyboard(KB_ACK);
	assert(output_count == 5 && last_keyboard_output == LED_CAPS_LOCK);
	keyboard(KB_ACK);
	assert(output_count == 5 && !kbdout.avail && !kbdout.expect_ack);
	timer_fire();
	puts("PASS: rapid LED updates converge to newest desired state, preserve in-flight byte and ordered ACKs");

	/* Busy before the initial command: coalesce a pending complete pair. */
	status = KB_IN_FULL; output_count = 0;
	for (unsigned n = 0; n < KBD_OUT_BUFSZ * 2; n++)
		set_leds(n % 2 ? LED_NUM_LOCK : LED_CAPS_LOCK);
	assert(!output_count && kbdout.avail == 2 && !kbdout.expect_ack);
	status = 0; timer_fire();
	assert(output_count == 1 && last_keyboard_output == LED_CODE);
	keyboard(KB_ACK);
	assert(output_count == 2 && last_keyboard_output == LED_NUM_LOCK);
	keyboard(KB_ACK); timer_fire();
	assert(!kbdout.avail && !kbdout.expect_ack);
	puts("PASS: busy controller retains only newest unsent complete LED transaction");

	controller_mode = 1;
	output_count = 0;
	status_error = 1;
	assert(!kb_wait() && !kbc_cmd0(KBC_DI_KBD) && kbc_read() == -1);
	assert(output_count == 0 && kb_init() != OK && irq_count == 0);
	status_error = 0;
	status = KB_IN_FULL;
	assert(!kbc_cmd0(KBC_DI_KBD) && output_count == 0);
	status = 0;
	fail_output_at = 1;
	assert(!kbc_cmd1(KBC_WR_RAM_CCB, 1) && output_count == 1);
	fail_output_at = 0;
	fail_status_at = status_reads + 2;
	assert(!kbc_cmd1(KBC_WR_RAM_CCB, 1) && output_count == 2);
	fail_status_at = 0;
	status = KB_OUT_FULL;
	data_error = 1;
	assert(kbc_read() == -1);
	data_error = 0;
	status = KB_OUT_FULL | KB_PARITY;
	data = 0x55;
	assert(kbc_read() == -1);
	status = KB_OUT_FULL | KB_AUX_BYTE;
	data = 0x55;
	assert(kbc_read() == -1);
	status = KB_OUT_FULL;
	data = 0x55;
	assert(kbc_read() == 0x55);
	puts("PASS: controller read/write failures and busy timeout stop initialization commands");

	status = 0;
	output_count = 0;
	controller_command = controller_ccb = aux_commands = aux_irq_count = 0;
	assert(kb_init() == OK && irq_count == 1 && !aux_irq_count &&
	    !aux_available && aux_commands == 0 && (controller_ccb & KBC_CCB_KBD_IRQ) &&
	    !(controller_ccb & KBC_CCB_AUX_IRQ) &&
	    kbdout.expect_ack && kbdout.avail == 1 && kbd_watchdog_set);
	unsigned init_outputs = output_count;
	keyboard(KB_ACK);
	keyboard(KB_ACK);
	timer_fire();
	assert(!kbd_watchdog_set && !kbdout.expect_ack && output_count == init_outputs+1);
	puts("PASS: normal one-channel controller initializes and completes initial LED transaction");

	for (controller_mode = 2; controller_mode <= 7; controller_mode++) {
		status = 0;
		output_count = irq_count = aux_irq_count = aux_commands = 0;
		controller_command = controller_ccb = 0;
		assert(kb_init() == OK);
		assert((controller_ccb & KBC_CCB_KBD_IRQ) != 0);
		if (controller_mode == 2) {
			assert(aux_available && aux_irq_count == 1 && irq_count == 2 &&
			    aux_commands == 2 && (controller_ccb & KBC_CCB_AUX_IRQ) &&
			    !(controller_ccb & KBC_CCB_AUX_DI));
		} else {
			assert(!aux_available && !aux_irq_count && irq_count == 1 &&
			    !(controller_ccb & KBC_CCB_AUX_IRQ));
		}
		keyboard(KB_ACK); keyboard(KB_ACK); timer_fire();
		assert(!kbd_watchdog_set && !kbdout.expect_ack);
		if (controller_mode == 2) {
			memset(&aux_mouse, 0, sizeof(aux_mouse));
			event_count = 0;
			aux(9); aux(2); aux(0);
			aux(8); aux(0); aux(0);
			assert(event_count == 3);
			event(0, 1, INPUT_PAGE_BUTTON, INPUT_BUTTON_1, 1, 0);
			event(1, 1, INPUT_PAGE_GD, INPUT_GD_X, 2, INPUT_FLAG_REL);
			event(2, 1, INPUT_PAGE_BUTTON, INPUT_BUTTON_1, 0, 0);
		}
	}
	puts("PASS: second-port toggle, interface test and source-specific ACKs; optional failures preserve keyboard");

	controller_mode = 0;
	event_count = 0;
	keyboard(SCAN_EXT1); keyboard(SCAN_CTRL); keyboard(SCAN_NUMLOCK);
	assert(event_count == 0);
	/* A real keyboard LED ACK handshake and a relative mouse packet do
	 * not alter the partially collected keyboard Pause sequence. */
	set_leds(LED_CAPS_LOCK);
	keyboard(KB_ACK); keyboard(KB_ACK);
	aux(8); aux(2); aux(0);
	assert(event_count == 1);
	event(0, 1, INPUT_PAGE_GD, INPUT_GD_X, 2, INPUT_FLAG_REL);
	keyboard(SCAN_EXT1); keyboard(SCAN_CTRL | SCAN_RELEASE);
	assert(event_count == 1);
	keyboard(SCAN_NUMLOCK | SCAN_RELEASE);
	assert(event_count == 3);
	event(1, 0, INPUT_PAGE_KEY, INPUT_KEY_PAUSE, INPUT_PRESS, 0);
	event(2, 0, INPUT_PAGE_KEY, INPUT_KEY_PAUSE, INPUT_RELEASE, 0);
	timer_fire();
	puts("PASS: complete Pause produces a single paired event across AUX/ACK traffic");

	/* No partial Pause may emit an event; decode the first ordinary
	 * byte following a mismatched prefix as a regular key. */
	static const unsigned char pause[] = {
		SCAN_EXT1, SCAN_CTRL, SCAN_NUMLOCK, SCAN_EXT1,
		SCAN_CTRL | SCAN_RELEASE, SCAN_NUMLOCK | SCAN_RELEASE
	};
	for (unsigned n = 1; n < sizeof(pause); n++) {
		event_count = 0;
		for (unsigned i = 0; i < n; i++)
			keyboard(pause[i]);
		assert(event_count == 0);
		keyboard(0x1e); keyboard(0x9e);
		assert(event_count == 2);
		event(0, 0, INPUT_PAGE_KEY, INPUT_KEY_A, INPUT_PRESS, 0);
		event(1, 0, INPUT_PAGE_KEY, INPUT_KEY_A, INPUT_RELEASE, 0);
	}
	puts("PASS: all five incomplete Pause prefixes recover at the next ordinary key");

	event_count = 0;
	keyboard(SCAN_EXT1); keyboard(SCAN_CTRL); keyboard(SCAN_NUMLOCK);
	deliver(KB_OUT_FULL | KB_PARITY, SCAN_EXT1);
	keyboard(0x1e); keyboard(0x9e);
	assert(event_count == 2);
	event(0, 0, INPUT_PAGE_KEY, INPUT_KEY_A, INPUT_PRESS, 0);
	event(1, 0, INPUT_PAGE_KEY, INPUT_KEY_A, INPUT_RELEASE, 0);
	puts("PASS: invalid keyboard byte discards incomplete Pause without a stuck key");

	event_count = 0;
	keyboard(SCAN_EXT1); keyboard(SCAN_CTRL);
	keyboard(SCAN_EXT0); keyboard(0x4d);
	keyboard(SCAN_EXT0); keyboard(SCAN_EXT0); keyboard(0xcd);
	assert(event_count == 2);
	event(0, 0, INPUT_PAGE_KEY, INPUT_KEY_RIGHT_ARROW, INPUT_PRESS, 0);
	event(1, 0, INPUT_PAGE_KEY, INPUT_KEY_RIGHT_ARROW, INPUT_RELEASE, 0);
	puts("PASS: repeated E0 and a new E0 after incomplete Pause preserve arrow keys");

	event_count = 0;
	keyboard(SCAN_EXT0); keyboard(0x2a); keyboard(SCAN_EXT0); keyboard(0x37);
	keyboard(SCAN_EXT0); keyboard(0xb7); keyboard(SCAN_EXT0); keyboard(0xaa);
	assert(event_count == 2);
	event(0, 0, INPUT_PAGE_KEY, INPUT_KEY_PRINT_SCREEN, INPUT_PRESS, 0);
	event(1, 0, INPUT_PAGE_KEY, INPUT_KEY_PRINT_SCREEN, INPUT_RELEASE, 0);
	puts("PASS: Print Screen emits only the real paired events, not synthetic Shift");

	event_count = 0;
	keyboard(SCAN_EXT0); keyboard(0x46); keyboard(SCAN_EXT0); keyboard(0xc6);
	assert(event_count == 2);
	event(0, 0, INPUT_PAGE_KEY, INPUT_KEY_PAUSE, INPUT_PRESS, 0);
	event(1, 0, INPUT_PAGE_KEY, INPUT_KEY_PAUSE, INPUT_RELEASE, 0);
	puts("PASS: extended Ctrl-Break/Pause mapping remains unchanged");

	/* Explicit keyboard RESEND is not an implicit timeout retransmit.
	 * The exact byte survives queuing a newer LED request, even when the
	 * pending buffer is reused after the old final payload was sent. */
	event_count = 0;
	output_count = 0;
	set_leds(LED_CAPS_LOCK);
	assert(output_count == 1 && last_keyboard_output == LED_CODE &&
	    kbdout.expect_ack && kbdout.avail == 1);
	keyboard(KB_RESEND);
	assert(output_count == 2 && last_keyboard_output == LED_CODE &&
	    kbdout.retries == 1 && kbdout.avail == 1 && kbdout.expect_ack);
	/* A mouse movement octet of the same value is not a request. */
	aux(8); aux(KB_RESEND); aux(0);
	assert(event_count == 1 && output_count == 2 && kbdout.retries == 1);
	event(0, 1, INPUT_PAGE_GD, INPUT_GD_X, 254, INPUT_FLAG_REL);
	keyboard(KB_ACK);
	assert(output_count == 3 && last_keyboard_output == LED_CAPS_LOCK &&
	    !kbdout.avail && kbdout.expect_ack && !kbdout.retries);
	set_leds(LED_NUM_LOCK);
	assert(output_count == 3 && kbdout.avail == 2);
	keyboard(KB_RESEND);
	assert(output_count == 4 && last_keyboard_output == LED_CAPS_LOCK &&
	    kbdout.retries == 1 && kbdout.avail == 2);
	keyboard(KB_ACK);
	assert(output_count == 5 && last_keyboard_output == LED_CODE);
	keyboard(KB_ACK);
	assert(output_count == 6 && last_keyboard_output == LED_NUM_LOCK);
	keyboard(KB_ACK);
	assert(!kbdout.avail && !kbdout.expect_ack);
	timer_fire();
	puts("PASS: explicit resend preserves exact command and payload across newer LED requests and AUX traffic");

	/* Failed transmission leaves the same explicit retry pending; a
	 * watchdog poll may retry the unsent byte without advancing the queue. */
	output_count = 0;
	set_leds(LED_CAPS_LOCK);
	output_error = 1;
	keyboard(KB_RESEND);
	assert(output_count == 2 && kbdout.resend_pending &&
	    kbdout.retries == 0 && kbdout.avail == 1 && kbdout.expect_ack);
	output_error = 0;
	timer_fire();
	assert(output_count == 3 && !kbdout.resend_pending &&
	    kbdout.retries == 1 && last_keyboard_output == LED_CODE);
	deliver(KB_OUT_FULL | KB_PARITY, KB_RESEND);
	assert(output_count == 3 && kbdout.retries == 1);
	keyboard(KB_ACK); keyboard(KB_ACK); timer_fire();
	assert(!kbdout.expect_ack && !kbd_watchdog_set);
	puts("PASS: failed resend write and corrupted reply cannot consume the queued transaction");

	/* One notification may cover several keyboard and mouse bytes,
	 * including a command ACK and a consumed parity-error byte. */
	event_count = output_count = 0;
	set_leds(LED_CAPS_LOCK);
	static const struct fixture_byte combined[] = {
		{KB_OUT_FULL, KB_ACK},
		{KB_OUT_FULL, SCAN_EXT0}, {KB_OUT_FULL, 0x4d},
		{KB_OUT_FULL | KB_AUX_BYTE, 9},
		{KB_OUT_FULL | KB_AUX_BYTE, 2},
		{KB_OUT_FULL | KB_AUX_BYTE, 0},
		{KB_OUT_FULL | KB_PARITY, 0x1e},
		{KB_OUT_FULL, 0x1e}, {KB_OUT_FULL, 0x9e}
	};
	load_burst(combined, sizeof(combined)/sizeof(combined[0]));
	assert(input_pos == input_count && output_count == 2 &&
	    last_keyboard_output == LED_CAPS_LOCK && kbdout.expect_ack);
	assert(event_count == 5 && !input_timer_set);
	event(0, 0, INPUT_PAGE_KEY, INPUT_KEY_RIGHT_ARROW, INPUT_PRESS, 0);
	event(1, 1, INPUT_PAGE_BUTTON, INPUT_BUTTON_1, 1, 0);
	event(2, 1, INPUT_PAGE_GD, INPUT_GD_X, 2, INPUT_FLAG_REL);
	event(3, 0, INPUT_PAGE_KEY, INPUT_KEY_A, INPUT_PRESS, 0);
	event(4, 0, INPUT_PAGE_KEY, INPUT_KEY_A, INPUT_RELEASE, 0);
	keyboard(KB_ACK); timer_fire();
	puts("PASS: one IRQ drains interleaved ACK, keyboard, mouse and corrupted input in order");

	/* Two whole budgets plus a partial budget: each invocation is bounded,
	 * while a dedicated timer drains remaining input without a new IRQ. */
	struct fixture_byte long_burst[KBD_INPUT_BUDGET * 2 + 4];
	for (unsigned n=0; n<sizeof(long_burst)/sizeof(long_burst[0]); n++)
		long_burst[n] = (struct fixture_byte){KB_OUT_FULL,
		    n%2 ? 0x9e : 0x1e};
	event_count = input_timer_count = 0;
	load_burst(long_burst, sizeof(long_burst)/sizeof(long_burst[0]));
	assert(event_count == KBD_INPUT_BUDGET && input_timer_set &&
	    input_timer_count == 1);
	input_timer_fire();
	assert(event_count == 2*KBD_INPUT_BUDGET && input_timer_set &&
	    input_timer_count == 2);
	input_timer_fire();
	assert(event_count == 2*KBD_INPUT_BUDGET+4 &&
	    !input_timer_set && input_callback == NULL);
	for (unsigned n=0; n<event_count; n++)
		event(n, 0, INPUT_PAGE_KEY, INPUT_KEY_A,
		    n%2 ? INPUT_RELEASE : INPUT_PRESS, 0);
	puts("PASS: coalesced input exceeding two budgets drains via deferred timer without dropping events");

	/* At exactly one budget the timer sees an empty port and terminates. */
	event_count = input_timer_count = 0;
	load_burst(long_burst, KBD_INPUT_BUDGET);
	assert(event_count == KBD_INPUT_BUDGET && input_timer_set);
	input_timer_fire();
	assert(event_count == KBD_INPUT_BUDGET && !input_timer_set &&
	    input_timer_count == 1);
	puts("PASS: deferred continuation stops at empty controller, with no free-running poll");

	/* If a second IRQ arrives before the timer, the already scheduled
	 * continuation must not be duplicated. */
	event_count = input_timer_count = 0;
	load_burst(long_burst, KBD_INPUT_BUDGET+4);
	assert(event_count == KBD_INPUT_BUDGET && input_timer_count == 1);
	pckbd_intr(0);
	assert(event_count == KBD_INPUT_BUDGET+4 && input_timer_count == 1);
	input_timer_fire();
	assert(event_count == KBD_INPUT_BUDGET+4 && !input_timer_set &&
	    input_timer_count == 1);
	puts("PASS: overlapping IRQ and deferred timer preserve events without duplicate callbacks");

	/* Transient status or data-port errors must not strand input waiting
	 * for a physical IRQ edge. Persistent errors never free-run. */
	for (unsigned fault = 0; fault < 2; fault++) {
		event_count = input_timer_count = 0;
		status_error = fault == 0;
		data_error = fault == 1;
		load_burst(long_burst, 2);
		assert(!event_count && input_timer_set && input_timer_count == 1);
		pckbd_intr(0);
		assert(!event_count && input_timer_set && input_timer_count == 1);
		status_error = data_error = 0;
		input_timer_fire();
		assert(event_count == 2 && !input_timer_set && input_timer_count == 1);
		event(0, 0, INPUT_PAGE_KEY, INPUT_KEY_A, INPUT_PRESS, 0);
		event(1, 0, INPUT_PAGE_KEY, INPUT_KEY_A, INPUT_RELEASE, 0);

		event_count = input_timer_count = 0;
		status_error = fault == 0;
		data_error = fault == 1;
		load_burst(long_burst, 2);
		assert(!event_count && input_timer_set && input_timer_count == 1);
		input_timer_fire();
		assert(!event_count && !input_timer_set && input_timer_count == 1);
		status_error = data_error = 0;
		pckbd_intr(0);
		assert(event_count == 2 && !input_timer_set);
		event(0, 0, INPUT_PAGE_KEY, INPUT_KEY_A, INPUT_PRESS, 0);
		event(1, 0, INPUT_PAGE_KEY, INPUT_KEY_A, INPUT_RELEASE, 0);
	}
	puts("PASS: status/data read error retries once without second IRQ or duplicate timer; permanent errors stop");

	/* A transient error on an ordinary budget continuation may itself
	 * schedule one retry. A successful retry resumes normal draining. */
	event_count = input_timer_count = 0;
	load_burst(long_burst, KBD_INPUT_BUDGET+4);
	assert(event_count == KBD_INPUT_BUDGET && input_timer_count == 1);
	data_error = 1;
	input_timer_fire();
	assert(event_count == KBD_INPUT_BUDGET && input_timer_set &&
	    input_timer_count == 2);
	data_error = 0;
	input_timer_fire();
	assert(event_count == KBD_INPUT_BUDGET+4 && !input_timer_set &&
	    input_timer_count == 2);
	puts("PASS: budget continuation recovers a transient controller read error");

	/* The retry makes measurable progress before a distinct read error;
	 * it can retry that error once without duplicating consumed input. */
	event_count = input_timer_count = 0;
	status_error = 1;
	load_burst(long_burst, 2);
	assert(event_count == 0 && input_timer_count == 1);
	status_error = 0;
	fail_status_at = status_reads + 2;
	input_timer_fire();
	assert(event_count == 1 && input_timer_set && input_timer_count == 2);
	fail_status_at = 0;
	input_timer_fire();
	assert(event_count == 2 && !input_timer_set && input_timer_count == 2);
	event(0, 0, INPUT_PAGE_KEY, INPUT_KEY_A, INPUT_PRESS, 0);
	event(1, 0, INPUT_PAGE_KEY, INPUT_KEY_A, INPUT_RELEASE, 0);
	puts("PASS: genuine progress permits one retry for a distinct subsequent read error");

	/* Repeated explicit RESEND is bounded per byte. Once the device state
	 * is ambiguous, quarantine LED output, but continue real key input. */
	output_count = event_count = 0;
	set_leds(LED_CAPS_LOCK);
	for (unsigned n = 0; n < KBD_RESEND_MAX; n++) {
		keyboard(KB_RESEND);
		assert(output_count == n+2 && last_keyboard_output == LED_CODE &&
		    kbdout.retries == n+1 && kbdout.expect_ack);
	}
	keyboard(KB_RESEND);
	assert(output_count == KBD_RESEND_MAX+1 && kbdout.leds_disabled &&
	    !kbdout.expect_ack && !kbdout.resend_pending && !kbdout.avail);
	set_leds(LED_NUM_LOCK);
	assert(output_count == KBD_RESEND_MAX+1);
	timer_fire();
	assert(!kbd_watchdog_set);
	keyboard(0x1e); keyboard(0x9e);
	assert(event_count == 2);
	event(0, 0, INPUT_PAGE_KEY, INPUT_KEY_A, INPUT_PRESS, 0);
	event(1, 0, INPUT_PAGE_KEY, INPUT_KEY_A, INPUT_RELEASE, 0);
	puts("PASS: bounded resend exhaustion quarantines LED output, not ordinary keyboard input");

	return 0;
}
