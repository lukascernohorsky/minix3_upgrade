/* Initial uniprocessor PC platform. Requires an initialized IDT, interrupts
 * disabled during controller setup, and firmware-initialized COM1. */
#include "kernel/kernel.h"
#include "kernel/clock.h"
#include "direct_utils.h"
#include "hw_intr.h"

#define COM1 0x3f8
#define MASTER 0x20
#define SLAVE 0xa0
#define PIT_HZ 1193182U
static irq_hook_t clock_hook;
static int clock_registered;

static inline unsigned char
read_port(unsigned short port)
{
    unsigned char value;
    __asm__ volatile ("inb %1,%0" : "=a"(value) : "Nd"(port));
    return value;
}

static inline void
write_port(unsigned short port, unsigned char byte)
{
    __asm__ volatile ("outb %0,%1" :: "a"(byte), "Nd"(port));
}

void direct_print_char(char ch)
{
    for (unsigned i = 0; i < 1000000; ++i) {
        unsigned char status = read_port(COM1+5);
        if (status == 0xff) return;
        if (status & 0x20) {
            write_port(COM1, (unsigned char)ch);
            return;
        }
    }
}

void ser_putc(char ch)
{
    if (ch == '\n') direct_print_char('\r');
    direct_print_char(ch);
}

void direct_print(const char *s)
{
    while (*s) ser_putc(*s++);
}

void direct_cls(void)
{
    direct_print("\033[2J\033[H");
}

int direct_read_char(unsigned char *ch)
{
    unsigned char status = read_port(COM1+5);
    if (!ch || status == 0xff || !(status & 1)) return 0;
    *ch = read_port(COM1);
    return 1;
}

void hw_intr_disable_all(void)
{
    write_port(SLAVE+1, 0xff);
    write_port(MASTER+1, 0xff);
}

int intr_init(int auto_eoi)
{
    if (auto_eoi) return -1;
    hw_intr_disable_all();
    write_port(MASTER, 0x11);
    write_port(SLAVE, 0x11);
    write_port(MASTER+1, AMD64_PIC_VECTOR);
    write_port(SLAVE+1, AMD64_PIC_VECTOR+8);
    write_port(MASTER+1, 4);
    write_port(SLAVE+1, 2);
    write_port(MASTER+1, 1);
    write_port(SLAVE+1, 1);
    hw_intr_disable_all();
    return 0;
}

void hw_intr_mask(int irq)
{
    if ((unsigned)irq >= NR_IRQ_VECTORS) return;
    unsigned short port = irq < 8 ? MASTER+1 : SLAVE+1;
    write_port(port, read_port(port) | (1u << (irq & 7)));
}

void hw_intr_unmask(int irq)
{
    if ((unsigned)irq >= NR_IRQ_VECTORS) return;
    unsigned short port = irq < 8 ? MASTER+1 : SLAVE+1;
    if (irq >= 8) write_port(MASTER+1, read_port(MASTER+1) & ~4u);
    write_port(port, read_port(port) & ~(1u << (irq & 7)));
}

void hw_intr_ack(int irq)
{
    if ((unsigned)irq >= NR_IRQ_VECTORS) return;
    if (irq >= 8) write_port(SLAVE, 0x20);
    write_port(MASTER, 0x20);
}

int init_local_timer(unsigned freq)
{
    if (freq == 0 || freq > PIT_HZ/2) return -1;
    unsigned divisor = (PIT_HZ + freq/2) / freq;
    if (divisor > 65536) return -1;
    hw_intr_mask(0);
    write_port(0x43, 0x34); /* channel 0, low/high, periodic rate generator */
    write_port(0x40, divisor & 0xff);
    write_port(0x40, (divisor >> 8) & 0xff);
    return 0;
}

int register_local_timer_handler(irq_handler_t fn)
{
    if (!fn || clock_registered) return -1;
    clock_hook.proc_nr_e = NONE;
    put_irq_handler(&clock_hook, 0, fn);
    clock_registered = 1;
    return 0;
}

void stop_local_timer(void) { hw_intr_mask(0); }
void restart_local_timer(void) { if (clock_registered) hw_intr_unmask(0); }

/* Periodic mode rearms in hardware. irq_handle owns the EOI. */
void arch_timer_int_handler(void) {}
