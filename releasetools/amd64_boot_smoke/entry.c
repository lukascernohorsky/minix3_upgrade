/* Experimental native x86-64 EFI execution proof; not a MINIX kernel. */
#if !defined(__x86_64__) || !defined(__LP64__)
#error "amd64 smoke requires the native x86-64 LP64 compiler model"
#endif

#include <stdint.h>
#include <stddef.h>

_Static_assert(sizeof(void *) == 8, "native pointers");
_Static_assert(sizeof(uintptr_t) == 8, "native address model");

/* The smoke device exists only in the isolated QEMU fixture. */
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

/* UEFI x64 uses Microsoft x64 ABI even on a SysV build host. */
__attribute__((ms_abi)) uint64_t efi_main(void *, void *);

/* An absolute reference supplies a real PE/COFF DIR64 base relocation. */
__attribute__((used)) static __typeof__(&efi_main) volatile entry_reloc = efi_main;

__attribute__((ms_abi)) uint64_t
efi_main(void *image_handle, void *system_table)
{
    (void)image_handle;
    (void)system_table;
    if (entry_reloc != efi_main)
        return UINT64_C(0x8000000000000007); /* EFI_DEVICE_ERROR */

    /* 115200 baud, 8N1, no UART interrupts. */
    port_write(UART + 1u, 0);
    port_write(UART + 3u, 0x80u);
    port_write(UART, 1);
    port_write(UART + 1u, 0);
    port_write(UART + 3u, 3);
    port_write(UART + 2u, 7);
    port_write(UART + 4u, 3);

    if (serial_write("\r\nMINIX AMD64 EFI SMOKE: ENTRY\r\n") != 0)
        return UINT64_C(0x8000000000000007); /* EFI_DEVICE_ERROR */
    return 0; /* firmware still owns boot services and memory */
}
