#ifndef MINIX_AMD64_BOOT_SERIAL_H
#define MINIX_AMD64_BOOT_SERIAL_H
#include <stdint.h>
/* Bounded early PC serial diagnostics before system services start. */
#define UART 0x3f8u
#define UART_POLL_LIMIT 1000000u

static void
port_write(uint16_t port, uint8_t value)
{
    __asm__ volatile("outb %0, %1" : : "a"(value), "Nd"(port));
}

static uint8_t
port_read(uint16_t port)
{
    uint8_t value;
    __asm__ volatile("inb %1, %0" : "=a"(value) : "Nd"(port));
    return value;
}

static int
serial_write(const char *text)
{
    while (*text) {
        unsigned int i;
        for (i = 0; i < UART_POLL_LIMIT; ++i)
            if (port_read(UART + 5u) & 0x20u)
                break;
        if (i == UART_POLL_LIMIT)
            return -1;
        port_write(UART, (uint8_t)*text++);
    }
    return 0;
}

#endif
