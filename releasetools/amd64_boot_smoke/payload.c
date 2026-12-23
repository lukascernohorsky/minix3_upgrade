/* Standalone test payload, not a MINIX kernel or firmware service. */
#if !defined(__x86_64__) || !defined(__LP64__)
#error "amd64 smoke requires the native x86-64 LP64 compiler model"
#endif
#include "serial.h"
#include "payload_contract.h"
#include <stddef.h>

static __attribute__((noreturn)) void
halt(void)
{
    for (;;) __asm__ volatile("hlt");
}

static int
contains(const struct smoke_descriptor *d, uint32_t type,
    uint64_t base, uint64_t bytes)
{
    uint64_t span, offset;
    if (d->type != type || d->pages > UINT64_MAX / SMOKE_PAGE_SIZE ||
        base < d->physical_start)
        return 0;
    span = d->pages * SMOKE_PAGE_SIZE;
    offset = base - d->physical_start;
    return offset <= span && bytes <= span - offset;
}

__attribute__((noreturn)) void
payload_entry(const struct smoke_handoff *info)
{
    uint64_t sp;
    int code_owned = 0, data_owned = 0;
    __asm__ volatile("mov %%rsp,%0" : "=r"(sp));
    if (!info || info->magic != SMOKE_MAGIC ||
        info->data_base != (uintptr_t)info || info->reserved != 0 ||
        info->data_base > UINT64_MAX - SMOKE_DATA_PAGES * SMOKE_PAGE_SIZE ||
        info->code_base > UINT64_MAX - SMOKE_PAGE_SIZE ||
        info->map_addr != info->data_base + SMOKE_PAGE_SIZE ||
        info->stack_base != info->map_addr + SMOKE_MAP_BYTES ||
        info->map_size == 0 || info->map_size > SMOKE_MAP_BYTES ||
        info->descriptor_size < sizeof(struct smoke_descriptor) ||
        info->descriptor_size % 8 != 0 ||
        info->map_size % info->descriptor_size != 0 ||
        info->descriptor_version != SMOKE_MEMORY_DESCRIPTOR_VERSION ||
        sp < info->stack_base || sp >= info->stack_base + SMOKE_STACK_PAGES * SMOKE_PAGE_SIZE)
        halt();
    for (uint64_t off = 0; off < info->map_size; off += info->descriptor_size) {
        struct smoke_descriptor d;
        unsigned char *dst = (void *)&d;
        const unsigned char *src = (const void *)(uintptr_t)(info->map_addr + off);
        for (size_t i = 0; i < sizeof(d); ++i)
            dst[i] = src[i];
        code_owned |= contains(&d, SMOKE_EFI_LOADER_CODE,
            info->code_base, SMOKE_PAGE_SIZE);
        data_owned |= contains(&d, SMOKE_EFI_LOADER_DATA,
            info->data_base, SMOKE_DATA_PAGES * SMOKE_PAGE_SIZE);
    }
    if (!code_owned || !data_owned)
        halt();
    (void)serial_write("\r\nMINIX AMD64 ELF64 PAYLOAD: OWNED STACK AND MAP\r\n");
    halt();
}
