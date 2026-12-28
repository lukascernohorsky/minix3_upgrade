/* Native PC shutdown. Same legacy keyboard/chipset/A20 reset operations
 * as the existing i386 architecture, with a native IDT layout and bounded
 * delay even before the local clock is calibrated. */
#include "kernel/kernel.h"
#include "arch_proto.h"
#include "native_pc_shutdown.h"
#include "hw_intr.h"
#include "direct_utils.h"
#include <sys/reboot.h>

enum amd64_shutdown_mode
amd64_pc_shutdown_mode(int how, int panicking)
{
    if (panicking) return AMD64_SHUTDOWN_RESET;
    if ((how & RB_POWERDOWN)==RB_POWERDOWN) return AMD64_SHUTDOWN_POWEROFF;
    if (how & RB_HALT) return AMD64_SHUTDOWN_HALT;
    return AMD64_SHUTDOWN_RESET;
}

void
amd64_pc_reset_attempts(const struct amd64_shutdown_io *io)
{
    void *arg=io->arg;
    /* PC keyboard reset pulse and chipset reset control. */
    io->write(arg,0x64,0xfe);
    io->delay(arg,100);
    io->write(arg,0x64,0xfe);
    io->delay(arg,100);
    io->write(arg,0xcf9,0x02);
    io->write(arg,0xcf9,0x06);
    io->delay(arg,500);

    /* Preserve the A20 gate while pulsing the alternate reset line.
     * Skip an absent port, exactly as with the legacy implementation. */
    uint8_t value=io->read(arg,0x92);
    if (value!=0xff) {
        if (value&1) io->write(arg,0x92,value&0xfe);
        io->write(arg,0x92,value|1);
        io->delay(arg,500);
    }
}

void
amd64_pc_poweroff_attempt(const struct amd64_shutdown_io *io)
{
    /* The existing legacy Bochs/QEMU compatibility command; native ACPI
     * shutdown is not available yet. If unsupported, halt safely. */
    const char command[]="Shutdown";
    for (unsigned i=0;i<sizeof(command)-1;++i)
        io->write(io->arg,0x8900,(uint8_t)command[i]);
}

static uint8_t
native_in(void *unused, uint16_t port)
{
    uint8_t value;
    (void)unused;
    __asm__ volatile("inb %1,%0":"=a"(value):"Nd"(port));
    return value;
}

static void
native_out(void *unused, uint16_t port, uint8_t value)
{
    (void)unused;
    __asm__ volatile("outb %0,%1"::"a"(value),"Nd"(port));
}

static void
reset_delay(void *unused, unsigned ms)
{
    uint64_t start,now;
    /* cpu_info.freq is published by actual native PIT calibration and is
     * zero before calibration. Do not call helpers that panic when early. */
    uint64_t cycles=(uint64_t)cpu_info[0].freq*1000*ms;
    unsigned polls=cycles ? 10000000U:100000U;
    (void)unused;
    if (cycles) {
        read_tsc_64(&start);
        do {
            arch_pause();
            read_tsc_64(&now);
        } while (now-start<cycles && --polls);
    } else {
        while (polls--) arch_pause();
    }
}

static const struct amd64_shutdown_io native_io={
    native_in,native_out,reset_delay,NULL
};

static __dead void
terminal_halt(void)
{
    /* Unlike scheduler idle, a terminal shutdown must never reenable IRQs. */
    for (;;) __asm__ volatile("cli; hlt":::"memory");
}

void
reset(void)
{
    __asm__ volatile("cli":::"memory");
    hw_intr_disable_all();
    amd64_pc_reset_attempts(&native_io);
    /* Last chance: a zero limit native IDT (10-byte descriptor), then
     * an interrupt. This is the native equivalent of the legacy reset. */
    const struct { uint16_t limit; uint64_t base; } __attribute__((packed)) no_idt={0,0};
    __asm__ volatile("lidt %0; int3"::"m"(no_idt):"memory");
    terminal_halt();
}

void
arch_shutdown(int how)
{
    __asm__ volatile("cli":::"memory");
    hw_intr_disable_all();
    switch (amd64_pc_shutdown_mode(how,kinfo.minix_panicing!=0)) {
    case AMD64_SHUTDOWN_RESET:
        if (kinfo.minix_panicing && !kinfo.do_serial_debug) {
            direct_cls();
            direct_print("MINIX panic; system diagnostics:\n");
            for (size_t i=0;i<sizeof(kmess.kmess_buf) && kmess.kmess_buf[i];++i)
                ser_putc(kmess.kmess_buf[i]);
            direct_print("\nSystem will reset.\n");
        }
        reset();
    case AMD64_SHUTDOWN_POWEROFF:
        amd64_pc_poweroff_attempt(&native_io);
        direct_print("Poweroff unavailable; halted.\n");
        terminal_halt();
    case AMD64_SHUTDOWN_HALT:
        terminal_halt();
    }
    terminal_halt();
}
