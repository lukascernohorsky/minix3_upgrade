/* Keyboard driver for PCs and ATs. */
#include <minix/drivers.h>
#include <minix/input.h>
#include <minix/inputdriver.h>

#include "pckbd.h"
#include "ps2_mouse.h"

/*
 * Data that is to be sent to the keyboard. Each byte is ACKed by the keyboard.
 * This is currently somewhat overpowered for its only purpose: setting LEDs.
 */
static struct kbdout {
	unsigned char buf[KBD_OUT_BUFSZ];
	int offset;
	int avail;
	int expect_ack;
	unsigned char inflight;
	unsigned int retries;
	int resend_pending;
	int leds_disabled;
} kbdout;

static int kbd_watchdog_set = 0;
static int kbd_alive = 1;
static minix_timer_t tmr_kbd_wd;
static minix_timer_t tmr_input;
static int input_timer_set;

static int irq_hook_id = -1;
static int aux_irq_hook_id = -1;

enum kbd_prefix_state {
	KBD_PREFIX_NONE = 0,
	KBD_PREFIX_E0,
	KBD_PREFIX_PAUSE
};
static unsigned int kbd_state = KBD_PREFIX_NONE;

static struct ps2_mouse_state aux_mouse;
static int aux_available = 0;

static void pckbd_leds(unsigned int);
static void pckbd_intr(unsigned int);
static void pckbd_alarm(clock_t);
static void kbd_send(void);
static void kbd_watchdog(int);
static void pckbd_drain_timer(int);

static struct inputdriver pckbd_tab = {
	.idr_leds	= pckbd_leds,
	.idr_intr	= pckbd_intr,
	.idr_alarm	= pckbd_alarm
};

/*
 * Arm the watchdog when work first becomes pending. A successful write
 * restarts its interval, giving each keyboard ACK a full second.
 */
static void
kbd_watchdog_arm(void)
{
	if (!kbd_watchdog_set) {
		set_timer(&tmr_kbd_wd, sys_hz(), kbd_watchdog, 0);
		kbd_watchdog_set = 1;
	}
}

/*
 * Retry queued writes on a quiet controller, but never blindly resend an
 * in-flight byte without an explicit RESEND. Device recovery/reset is not
 * implemented; retain the transaction and report a stalled keyboard.
 */
static void
kbd_watchdog(int arg __unused)
{
	kbd_watchdog_set = 0;
	if (!kbdout.avail && !kbdout.expect_ack)
		return;	/* Watchdog is no longer needed */

	if (!kbd_alive)
		printf("PCKBD: watchdog should reset keyboard\n");
	kbd_alive = 0;

	if (!kbdout.expect_ack || kbdout.resend_pending)
		kbd_send();
	kbd_watchdog_arm();
}

/*
 * Send queued data to the keyboard.
 */
static void
kbd_send(void)
{
	u32_t sb;
	unsigned char byte;
	int r;

	if (kbdout.leds_disabled || (!kbdout.avail && !kbdout.expect_ack))
		return;
	kbd_watchdog_arm();
	if (kbdout.expect_ack && !kbdout.resend_pending)
		return;

	if ((r = sys_inb(KB_STATUS, &sb)) != OK) {
		printf("PCKBD: send sys_inb() failed (1): %d\n", r);
		return;
	}

	if (sb & (KB_OUT_FULL | KB_IN_FULL)) {
		printf("PCKBD: not sending (1): sb = 0x%x\n", sb);
		return;
	}
	micro_delay(KBC_IN_DELAY);
	if ((r = sys_inb(KB_STATUS, &sb)) != OK) {
		printf("PCKBD: send sys_inb() failed (2): %d\n", r);
		return;
	}
	if (sb & (KB_OUT_FULL | KB_IN_FULL)) {
		printf("PCKBD: not sending (2): sb = 0x%x\n", sb);
		return;
	}

	/* Okay, buffer is really empty */
	byte = kbdout.resend_pending ? kbdout.inflight : kbdout.buf[kbdout.offset];
	if ((r = sys_outb(KEYBD, byte)) != OK) {
		printf("PCKBD: send sys_outb() failed: %d\n", r);
		return;
	}
	if (kbdout.resend_pending) {
		kbdout.retries++;
		kbdout.resend_pending = 0;
	} else {
		kbdout.inflight = byte;
		kbdout.retries = 0;
		kbdout.offset++;
		kbdout.avail--;
	}
	kbdout.expect_ack = 1;

	kbd_alive = 1;
	set_timer(&tmr_kbd_wd, sys_hz(), kbd_watchdog, 0);
	kbd_watchdog_set = 1;
}

/*
 * Try to obtain input from the keyboard.
 */
enum kbd_scan_result {
	KBD_SCAN_EMPTY, KBD_SCAN_ERROR, KBD_SCAN_CONSUMED, KBD_SCAN_EVENT
};

static enum kbd_scan_result
scan_keyboard(unsigned char *bp, int *isauxp)
{
	u32_t b, sb;
	enum pckbd_byte_kind kind;
	int r;

	if ((r = sys_inb(KB_STATUS, &sb)) != OK) {
		printf("PCKBD: scan sys_inb() failed (1): %d\n", r);
		ps2_mouse_discard_partial(&aux_mouse);
		kbd_state = KBD_PREFIX_NONE;
		return KBD_SCAN_ERROR;
	}
	if (!(sb & KB_OUT_FULL))
		return KBD_SCAN_EMPTY;
	if ((r = sys_inb(KEYBD, &b)) != OK) {
		printf("PCKBD: scan sys_inb() failed (2): %d\n", r);
		if (sb & KB_AUX_BYTE)
			ps2_mouse_discard_partial(&aux_mouse);
		else
			kbd_state = KBD_PREFIX_NONE;
		return KBD_SCAN_ERROR;
	}
	kind = pckbd_classify_byte(sb, b, kbdout.expect_ack != 0);
	if (kind == PCKBD_BYTE_BAD_AUX) {
		ps2_mouse_discard_partial(&aux_mouse);
		return KBD_SCAN_CONSUMED;
	}
	if (kind == PCKBD_BYTE_BAD_KEYBOARD) {
		kbd_state = KBD_PREFIX_NONE;
		return KBD_SCAN_CONSUMED;
	}
	if (kind == PCKBD_BYTE_KEYBOARD_ACK) {
		kbdout.expect_ack = 0;
		kbdout.resend_pending = 0;
		kbdout.retries = 0;
		kbd_alive = 1;
		return KBD_SCAN_CONSUMED;
	}
	if (kind == PCKBD_BYTE_KEYBOARD_RESEND) {
		if (kbdout.retries >= KBD_RESEND_MAX) {
			/* Device command state is unknown; do not send another LED
			 * transaction. Ordinary input routing continues. */
			kbdout.leds_disabled = 1;
			kbdout.avail = kbdout.offset = 0;
			kbdout.expect_ack = kbdout.resend_pending = 0;
			printf("PCKBD: LED resend limit reached; disabling LED writes\n");
		} else {
			kbdout.resend_pending = 1;
		}
		return KBD_SCAN_CONSUMED;
	}
	if (bp)
		*bp = b;
	if (isauxp)
		*isauxp = (kind == PCKBD_BYTE_AUX);
	return KBD_SCAN_EVENT;
}

/*
 * Wait until the controller is ready.  Return TRUE on success, FALSE on
 * timeout.  Since this may discard input, only use during initialization.
 */
static int
kb_wait(void)
{
	spin_t spin;
	u32_t status;
	int r, isaux;
	unsigned char byte;

	SPIN_FOR(&spin, KBC_WAIT_TIME) {
		if ((r = sys_inb(KB_STATUS, &status)) != OK) {
			printf("PCKBD: wait sys_inb() failed: %d\n", r);
			return FALSE;
		}
		if (status & KB_OUT_FULL)
			(void) scan_keyboard(&byte, &isaux);
		if (!(status & (KB_IN_FULL | KB_OUT_FULL)))
			return TRUE;		/* wait until ready */
	}

	printf("PCKBD: wait timeout\n");
	return FALSE;
}

/*
 * Set the LEDs on the caps, num, and scroll lock keys.
 */
static void
set_leds(unsigned char ledmask)
{
	if (kbdout.leds_disabled)
		return;
	/* LED requests are complete desired masks, not independent events.
	 * Keep the newest unsent mask. If LED_CODE was sent, its pending
	 * parameter is still safe to update; a transmitted byte remains
	 * immutable in inflight until its ACK or explicit RESEND. */
	if (kbdout.avail != 0) {
		kbdout.buf[kbdout.offset + kbdout.avail - 1] = ledmask;
	} else {
		kbdout.offset = 0;
		kbdout.buf[0] = LED_CODE;
		kbdout.buf[1] = ledmask;
		kbdout.avail = 2;
	}
	if (!kbdout.expect_ack || kbdout.resend_pending)
		kbd_send();
}

/*
 * Send a command to the keyboard.
 */
static int
kbc_cmd0(int cmd)
{
	int r;

	if (!kb_wait())
		return FALSE;
	if ((r = sys_outb(KB_COMMAND, cmd)) != OK) {
		printf("PCKBD: cmd0 sys_outb() failed: %d\n", r);
		return FALSE;
	}
	return TRUE;
}

/*
 * Send a command to the keyboard, including data.
 */
static int
kbc_cmd1(int cmd, int data)
{
	int r;

	if (!kbc_cmd0(cmd) || !kb_wait())
		return FALSE;
	if ((r = sys_outb(KEYBD, data)) != OK) {
		printf("PCKBD: cmd1 sys_outb() failed: %d\n", r);
		return FALSE;
	}
	return TRUE;
}

/*
 * Wait at most one second for a controller reply, or return -1.
 */
static int
kbc_read_reply(int aux)
{
	u32_t byte, status;
	spin_t spin;
	int r;

	SPIN_FOR(&spin, KBC_READ_TIME) {
		if ((r = sys_inb(KB_STATUS, &status)) != OK) {
			printf("PCKBD: read sys_inb() failed (1): %d\n", r);
			return -1;
		}
		if (status & KB_OUT_FULL) {
			micro_delay(KBC_IN_DELAY);
			if ((r = sys_inb(KEYBD, &byte)) != OK) {
				printf("PCKBD: read sys_inb() failed (2): %d\n", r);
				return -1;
			}
			if ((status & (KB_TIMEOUT | KB_PARITY)) ||
			    !!(status & KB_AUX_BYTE) != !!aux)
				continue; /* not a valid reply from the requested source */
			return byte;
		}
	}

	printf("PCKBD: read timeout\n");
	return -1;
}

static int
kbc_read(void)
{
	return kbc_read_reply(FALSE);
}

/*
 * Probe the second port while interrupts are disabled and before normal
 * input routing starts. The first-port disable bit is not evidence of
 * AUX capability. A controller must actually toggle its second clock
 * and pass the auxiliary interface test, then acknowledge both commands.
 * A missing mouse or unresponsive optional interface leaves keyboard
 * initialization available. Runtime packets are never consumed here.
 */
static int
kb_probe_aux(int ccb)
{
	int enabled;

	if (!(ccb & KBC_CCB_AUX_DI))
		return FALSE;
	if (!kbc_cmd0(KBC_EN_AUX) || !kbc_cmd0(KBC_RD_RAM_CCB))
		goto unavailable;
	enabled = kbc_read();
	if (enabled < 0 || (enabled & KBC_CCB_AUX_DI))
		goto unavailable;
	if (!kbc_cmd0(KBC_TEST_AUX) || kbc_read() != 0)
		goto unavailable;
	if (!kbc_cmd1(KBC_WRITE_AUX, KBC_AUX_DEFAULTS) ||
	    kbc_read_reply(TRUE) != KB_ACK ||
	    !kbc_cmd1(KBC_WRITE_AUX, KBC_AUX_REPORT) ||
	    kbc_read_reply(TRUE) != KB_ACK)
		goto unavailable;
	return TRUE;

unavailable:
	(void) kbc_cmd0(KBC_DI_AUX);
	return FALSE;
}

/*
 * Initialize the keyboard hardware.
 */
static int
kb_init(void)
{
	int r, ccb;

	/* Disable the keyboard and AUX. */
	if (!kbc_cmd0(KBC_DI_KBD) || !kbc_cmd0(KBC_DI_AUX))
		return EGENERIC;

	/* Discard leftover keystroke. */
	scan_keyboard(NULL, NULL);

	/* Get the current configuration byte. */
	if (!kbc_cmd0(KBC_RD_RAM_CCB))
		return EGENERIC;
	ccb = kbc_read();
	if (ccb < 0)
		return EGENERIC;

	aux_available = FALSE;

	/* Execute Controller Self Test. */
	if (!kbc_cmd0(0xAA))
		return EGENERIC;
	r = kbc_read();
	if (r != 0x55){
		printf("PCKBD: Controller self-test failed.\n");
		return EGENERIC;
	}

	/* Self-test may reset configuration. Restore the saved settings with
	 * IRQs off, then verify the actual second-port state after disabling. */
	ccb &= ~(KBC_CCB_KBD_IRQ | KBC_CCB_AUX_IRQ);
	if (!kbc_cmd0(KBC_DI_KBD) || !kbc_cmd0(KBC_DI_AUX) ||
	    !kbc_cmd1(KBC_WR_RAM_CCB, ccb) ||
	    !kbc_cmd0(KBC_RD_RAM_CCB))
		return EGENERIC;
	ccb = kbc_read();
	if (ccb < 0)
		return EGENERIC;
	aux_available = kb_probe_aux(ccb);

	/* Set interrupt handler and enable keyboard IRQ. */
	irq_hook_id = KEYBOARD_IRQ;	/* id to be returned on interrupt */
	r = sys_irqsetpolicy(KEYBOARD_IRQ, IRQ_REENABLE, &irq_hook_id);
	if (r != OK)
		panic("Couldn't set keyboard IRQ policy: %d", r);
	if ((r = sys_irqenable(&irq_hook_id)) != OK)
		panic("Couldn't enable keyboard IRQs: %d", r);

	/* Activate IRQ bit for the keyboard. */
	ccb |= KBC_CCB_KBD_IRQ;
	ccb &= ~KBC_CCB_AUX_IRQ;

	if (aux_available != 0) {
		/* Set AUX interrupt handler and enable AUX IRQ. */
		aux_irq_hook_id = KBD_AUX_IRQ;	/* id to be returned on interrupt */
		r = sys_irqsetpolicy(KBD_AUX_IRQ, IRQ_REENABLE, &aux_irq_hook_id);
		if (r != OK)
			panic("Couldn't set AUX IRQ policy: %d", r);
		if ((r = sys_irqenable(&aux_irq_hook_id)) != OK)
			panic("Couldn't enable AUX IRQs: %d", r);

		/* Activate IRQ for AUX. */
		ccb |= KBC_CCB_AUX_IRQ;
		ccb &= ~KBC_CCB_AUX_DI;
	}

	/* Enable interrupt(s). */
	if (!kbc_cmd1(KBC_WR_RAM_CCB, ccb))
		return EGENERIC;

	/* Re-enable the keyboard device. */
	if (!kbc_cmd0(KBC_EN_KBD))
		return EGENERIC;

	/* Set the initial LED state. */
	if (!kb_wait())
		return EGENERIC;

	set_leds(0);
	return OK;
}

/*
 * Process a keyboard scancode.
 */
static void
kbd_process(unsigned char scode)
{
	/* Translated set-1 Pause is a six-byte sequence with no separate
	 * release packet. Wait for the complete sequence before emitting a
	 * paired press/release; a truncated prefix cannot leave Pause down. */
	static const unsigned char pause_tail[] = {
		SCAN_CTRL, SCAN_NUMLOCK, SCAN_EXT1,
		SCAN_CTRL | SCAN_RELEASE, SCAN_NUMLOCK | SCAN_RELEASE
	};
	unsigned int pos;
	int press, index, page, code;

	if (kbd_state >= KBD_PREFIX_PAUSE) {
		pos = kbd_state - KBD_PREFIX_PAUSE;
		if (pos < sizeof(pause_tail) && scode == pause_tail[pos]) {
			if (pos + 1 == sizeof(pause_tail)) {
				kbd_state = KBD_PREFIX_NONE;
				inputdriver_send_event(FALSE, INPUT_PAGE_KEY,
				    INPUT_KEY_PAUSE, INPUT_PRESS, 0);
				inputdriver_send_event(FALSE, INPUT_PAGE_KEY,
				    INPUT_KEY_PAUSE, INPUT_RELEASE, 0);
			} else {
				kbd_state++;
			}
			return;
		}
		/* A mismatch is not part of Pause; resume ordinary decoding
		 * with this byte, including a new E0/E1 prefix. */
		kbd_state = KBD_PREFIX_NONE;
	}

	/* A repeated prefix starts a new extended key. Do not silently
	 * consume it as an unmapped escaped scan code. The existing escaped
	 * table still suppresses Print Screen's synthetic shift bytes. */
	if (scode == SCAN_EXT0) {
		kbd_state = KBD_PREFIX_E0;
		return;
	}
	if (scode == SCAN_EXT1) {
		kbd_state = KBD_PREFIX_PAUSE;
		return;
	}

	press = !(scode & SCAN_RELEASE) ? INPUT_PRESS : INPUT_RELEASE;
	index = scode & ~SCAN_RELEASE;
	if (kbd_state == KBD_PREFIX_E0) {
		page = scanmap_escaped[index].page;
		code = scanmap_escaped[index].code;
	} else {
		page = scanmap_normal[index].page;
		code = scanmap_normal[index].code;
	}
	kbd_state = KBD_PREFIX_NONE;

	if (page)
		inputdriver_send_event(FALSE /*mouse*/, page, code, press, 0);
}

/*
 * Process an auxiliary (mouse) scancode.
 */
static void
kbdaux_process(unsigned char scode)
{
	struct ps2_mouse_sample sample;
	int i;

	if (!ps2_mouse_feed(&aux_mouse, scode, &sample))
		return;

	for (i = 0; i < 3; i++)
		if (sample.changed & (1U << i))
			inputdriver_send_event(TRUE /*mouse*/,
			    INPUT_PAGE_BUTTON, INPUT_BUTTON_1 + i,
			    !!(sample.buttons & (1U << i)), 0);

	/* Preserve the existing raw axis orientation and relative flags. */
	if (sample.dx != 0)
		inputdriver_send_event(TRUE /*mouse*/, INPUT_PAGE_GD,
		    INPUT_GD_X, sample.dx, INPUT_FLAG_REL);
	if (sample.dy != 0)
		inputdriver_send_event(TRUE /*mouse*/, INPUT_PAGE_GD,
		    INPUT_GD_Y, sample.dy, INPUT_FLAG_REL);
}

/*
 * Set keyboard LEDs.
 */
static void
pckbd_leds(unsigned int leds)
{
	unsigned char b;

	b = 0;
	if (leds & (1 << INPUT_LED_NUMLOCK)) b |= LED_NUM_LOCK;
	if (leds & (1 << INPUT_LED_CAPSLOCK)) b |= LED_CAPS_LOCK;
	if (leds & (1 << INPUT_LED_SCROLLLOCK)) b |= LED_SCROLL_LOCK;

	set_leds(b);
}

/*
 * Drain controller input, with at most one retry without progress.
 */
static void
pckbd_drain_input(int allow_error_retry)
{
	unsigned int n;
	unsigned char scode;
	int isaux;
	enum kbd_scan_result result;

	/* Process coalesced bytes from either controller source. ACKs and
	 * invalid consumed bytes must not conceal later input. */
	for (n = 0; n < KBD_INPUT_BUDGET; n++) {
		result = scan_keyboard(&scode, &isaux);
		if (result == KBD_SCAN_ERROR) {
			/* Retry once after a read failure without waiting for
			 * a fresh IRQ. A persistent failure cannot free-run. */
			if (allow_error_retry && !input_timer_set) {
				set_timer(&tmr_input, 1, pckbd_drain_timer, 1);
				input_timer_set = 1;
			}
			return;
		}
		if (result == KBD_SCAN_EMPTY) {
			if ((kbdout.avail && !kbdout.expect_ack) ||
			    kbdout.resend_pending)
				kbd_send();
			return;
		}
		/* A consumed byte establishes progress; a subsequent read
		 * failure may receive its own bounded retry. */
		allow_error_retry = 1;
		if (result == KBD_SCAN_EVENT) {
			if (isaux)
				kbdaux_process(scode);
			else
				kbd_process(scode);
		}
	}
	/* Avoid monopolizing the input service. Ensure bytes already
	 * pending at the budget boundary get another chance, even if
	 * the controller never delivers another edge. */
	if (!input_timer_set) {
		set_timer(&tmr_input, 1, pckbd_drain_timer, 0);
		input_timer_set = 1;
	}
}

static void
pckbd_intr(unsigned int UNUSED(mask))
{
	pckbd_drain_input(1);
}

static void
pckbd_drain_timer(int error_retry)
{
	input_timer_set = 0;
	pckbd_drain_input(!error_retry);
}

/*
 * Process a timer signal.
 */
static void
pckbd_alarm(clock_t stamp)
{
	expire_timers(stamp);
}

/*
 * Initialize the driver.
 */
static int
pckbd_init(int UNUSED(type), sef_init_info_t *UNUSED(info))
{
	int flags = INPUT_DEV_KBD;
	/* Initialize the watchdog and deferred input timers. */
	init_timer(&tmr_kbd_wd);
	init_timer(&tmr_input);

	/* Initialize the keyboard. */
	int r;
	if((r = kb_init())!=OK){
		return r;
	}

	/* Announce the driver's presence. */
	if (aux_available != 0)
		flags |= INPUT_DEV_MOUSE;
	inputdriver_announce(flags);

	return OK;
}

/*
 * Set callback routines and let SEF initialize.
 */
static void
pckbd_startup(void)
{
	sef_setcb_init_fresh(pckbd_init);

	sef_startup();
}

/*
 * PC keyboard/mouse driver task.
 */
int
main(void)
{
	pckbd_startup();

	inputdriver_task(&pckbd_tab);

	return 0;
}
