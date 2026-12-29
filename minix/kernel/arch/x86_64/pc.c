/* Initial uniprocessor PC platform. Requires an initialized IDT, interrupts
 * disabled during controller setup, and firmware-initialized COM1. */
#include "kernel/kernel.h"
#include "kernel/clock.h"
#include "direct_utils.h"
#include "hw_intr.h"
#include "native_boot_vm.h"
#include "kernel/system.h"
#include <sys/reboot.h>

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

/* An RTC driver needs a specific RS assignment. Keep the index per
 * transaction and select it immediately before the data byte, so another
 * service cannot inherit the selection or access unrelated CMOS bytes. */
static int
rtc_byte(struct proc *caller, message *m, int port, int request)
{
    static endpoint_t owner=NONE;
    static int index_reg=-1;
    struct priv *sp=priv(caller);
    if (caller->p_nr<NR_BOOT_MODULES || !(sp->s_flags&CHECK_IO_PORT) ||
        sp->s_nr_io_range!=1 || sp->s_io_tab[0].ior_base!=0x70 ||
        sp->s_io_tab[0].ior_limit!=0x71) return EPERM;
    if (port==0x70 && request==DIO_OUTPUT_BYTE) {
        owner=NONE;
        switch (m->m_lsys_krn_sys_devio.value) {
        case 0: case 2: case 4: case 7: case 8: case 9:
        case 10: case 11: case 13: case 14:
            index_reg=m->m_lsys_krn_sys_devio.value;
            owner=caller->p_endpoint;
            return OK;
        default: return EPERM;
        }
    }
    if (port!=0x71 || owner!=caller->p_endpoint) return EPERM;
    owner=NONE;
    if (request==DIO_OUTPUT_BYTE &&
        (index_reg>=13 || m->m_lsys_krn_sys_devio.value>255)) return EPERM;
    write_port(0x70,(unsigned char)index_reg);
    if (request==DIO_INPUT_BYTE)
        m->m_krn_lsys_sys_devio.value=read_port(0x71);
    else write_port(0x71,(unsigned char)m->m_lsys_krn_sys_devio.value);
    return OK;
}

int
do_devio(struct proc *caller, message *m)
{
    static const int uart[]={0x3f8,0x2f8,0x3e8,0x2e8};
    if (!caller || !amd64_boot_copy_ready(caller) ||
        !priv(caller) || priv(caller)->s_proc_nr!=caller->p_nr ||
        !(priv(caller)->s_flags&SYS_PROC))
        return EPERM;
    int port=m->m_lsys_krn_sys_devio.port;
    int request=m->m_lsys_krn_sys_devio.request;
    if (request!=DIO_INPUT_BYTE && request!=DIO_OUTPUT_BYTE) return EINVAL;
    if (caller!=proc_addr(TTY_PROC_NR)) return rtc_byte(caller,m,port,request);
    unsigned line;
    for (line=0;line<__arraycount(uart);line++)
        if (port>=uart[line] && port<uart[line]+8) break;
    if (line==__arraycount(uart)) return EPERM;
    const char *reserved=env_get(SERVARNAME);
    if (reserved && reserved[0]=='0'+(int)line && !reserved[1])
        return EBUSY;
    struct priv *sp=priv(caller);
    if (sp->s_flags&CHECK_IO_PORT) {
        if (sp->s_nr_io_range<0 || sp->s_nr_io_range>NR_IO_RANGE) return EPERM;
        int i;
        for (i=0;i<sp->s_nr_io_range;i++)
            if (port>=sp->s_io_tab[i].ior_base && port<=sp->s_io_tab[i].ior_limit)
                break;
        if (i==sp->s_nr_io_range) return EPERM;
    }
    if (request==DIO_INPUT_BYTE)
        m->m_krn_lsys_sys_devio.value=read_port((unsigned short)port);
    else {
        if (m->m_lsys_krn_sys_devio.value>255) return EINVAL;
        write_port((unsigned short)port,(unsigned char)m->m_lsys_krn_sys_devio.value);
    }
    return OK;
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

/* PIT channel 2, mode 0, approximately 50 ms. Preserve the speaker
 * control byte; do not touch channel 0 or use a guessed CPU frequency.
 * Bound the poll so absent/broken timer hardware fails closed. */
int
amd64_pit_calibrate_tsc(uint64_t *cycles_per_ms)
{
    enum { COUNT=(PIT_HZ+10)/20, POLLS=10000000 };
    if (!cycles_per_ms || clock_registered) return EINVAL;
    unsigned char saved=read_port(0x61);
    if (saved==0xff) return ENODEV;
    write_port(0x61,saved&~3u);
    write_port(0x43,0xb0);
    write_port(0x42,COUNT&0xff);
    write_port(0x42,COUNT>>8);
    int status=EIO;
    unsigned i;
    for (i=0;i<POLLS && (read_port(0x61)&0x20);++i) ;
    if (i<POLLS) {
        uint64_t start,end;
        read_tsc_64(&start);
        write_port(0x61,(saved&~2u)|1u);
        for (i=0;i<POLLS && !(read_port(0x61)&0x20);++i)
            __asm__ volatile("pause");
        read_tsc_64(&end);
        if (i<POLLS && end>start && end-start<=UINT64_MAX/PIT_HZ) {
            uint64_t rate=(end-start)*PIT_HZ/(COUNT*UINT64_C(1000));
            if (rate>=1000 && rate<=UINT64_C(100000000)) {
                *cycles_per_ms=rate;
                status=OK;
            }
        }
    }
    write_port(0x61,(read_port(0x61)&~3u)|(saved&3u));
    return status;
}

/* The native UP kernel only enters this idle window with IF clear. */
void
halt_cpu(void)
{
    __asm__ volatile("sti; hlt; cli":::"memory");
}

/* The firmware boot services have already terminated. Use the supported
 * PC reset controllers rather than calling an invalid EFI service pointer. */
static void
reset_wait(void)
{
    for (unsigned i=0;i<1000000;++i)
        __asm__ volatile("pause");
}

__dead void
reset(void)
{
    __asm__ volatile("cli":::"memory");
    hw_intr_disable_all();
    /* 8042 reset if present and its command buffer becomes available. */
    for (unsigned attempt=0;attempt<2;++attempt) {
        unsigned i;
        for (i=0;i<100000;++i) {
            unsigned char st=read_port(0x64);
            if (st==0xff) break;
            if (!(st&2)) {
                write_port(0x64,0xfe);
                break;
            }
        }
        reset_wait();
    }
    write_port(0xcf9,0x02);
    write_port(0xcf9,0x06);
    reset_wait();
    unsigned char a20=read_port(0x92);
    if (a20!=0xff) {
        write_port(0x92,a20&~1u);
        write_port(0x92,a20|1u);
        reset_wait();
    }
    /* A null IDT makes an architecturally defined shutdown/triple fault
     * the final reset fallback. Do not execute arbitrary firmware code. */
    struct { uint16_t limit; uint64_t base; } __attribute__((packed)) empty={0,0};
    __asm__ volatile("lidt %0; int3"::"m"(empty):"memory");
    for (;;) __asm__ volatile("cli; hlt":::"memory");
}


__dead void
arch_shutdown(int how)
{
    __asm__ volatile("cli":::"memory");
    hw_intr_disable_all();
    if ((how&RB_POWERDOWN)==RB_POWERDOWN) {
        /* Native ACPI S5 has not yet been discovered; a safe halted
         * machine is preferable to writes to guessed ACPI I/O ports. */
        direct_print("Native ACPI power-off unavailable; CPU halted.\n");
    } else if (!(how&RB_HALT) || kinfo.minix_panicing) {
        reset();
    }
    for (;;) __asm__ volatile("cli; hlt":::"memory");
}

/* Early serial diagnostics only. Once the admitted terminal service
 * owns the console, the clock interrupt must never consume its input. */
void
do_ser_debug(void)
{
    unsigned char ch;
    if (!kinfo.do_serial_debug || amd64_boot_copy_ready(proc_addr(TTY_PROC_NR))
        || !direct_read_char(&ch)) return;
    serial_debug_active=1;
    if (ch=='1') ser_dump_proc();
    else if (ch=='2') {
        for (unsigned q=0;q<NR_SCHED_QUEUES;++q) {
            struct proc *p=get_cpulocal_var(run_q_head)[q];
            if (p) printf("queue %u: %s (%d)\n",q,p->p_name,p->p_endpoint);
        }
    }
    serial_debug_active=0;
}
