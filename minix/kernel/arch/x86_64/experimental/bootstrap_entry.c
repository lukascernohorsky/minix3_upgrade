/* Standalone test payload, not a MINIX kernel or firmware service. */
#if !defined(__x86_64__) || !defined(__LP64__)
#error "amd64 smoke requires the native x86-64 LP64 compiler model"
#endif
#include "serial.h"
#include "payload_contract.h"
#include "private_paging.h"
#include "cpu_tables.h"
#include "bootstrap_entry_abi.h"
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

/* This experiment deliberately supports only ordinary four-level long-mode
 * paging in the isolated VM, with NX available and no PCID. */
static void
cpuid(uint32_t leaf, uint32_t *a, uint32_t *d)
{
    uint32_t b, c;
    __asm__ volatile("cpuid" : "=a"(*a), "=b"(b), "=c"(c), "=d"(*d) : "a"(leaf), "c"(0));
}

static int
activate_private(const struct smoke_handoff *info, const struct smoke_tables *tables)
{
    uint32_t a, d, phys_bits, lo, hi;
    uint64_t cr0, cr3, cr4, max_phys;
    cpuid(0x80000000u, &a, &d);
    if (a < 0x80000008u)
        return -1;
    cpuid(0x80000001u, &a, &d);
    if (!(d & (1u << 20))) /* NX */
        return -1;
    cpuid(0x80000008u, &a, &d);
    phys_bits = a & 0xffu;
    if (phys_bits < 32 || phys_bits > 52)
        return -1;
    max_phys = UINT64_C(1) << phys_bits;
    if (info->code_base > max_phys - SMOKE_PAGE_SIZE ||
        info->data_base > max_phys - SMOKE_DATA_PAGES * SMOKE_PAGE_SIZE)
        return -1;
    __asm__ volatile("mov %%cr4,%0" : "=r"(cr4));
    if (!(cr4 & (UINT64_C(1) << 5)) || /* PAE */
        (cr4 & ((UINT64_C(1) << 12) | (UINT64_C(1) << 17)))) /* LA57, PCIDE */
        return -1;

    /* NXE and supervisor write-protect are enabled before selecting tables.
     * Flush any inherited global translations by switching PGE off. */
    __asm__ volatile("rdmsr" : "=a"(lo), "=d"(hi) : "c"(0xc0000080u));
    lo |= 1u << 11;
    __asm__ volatile("wrmsr" : : "a"(lo), "d"(hi), "c"(0xc0000080u) : "memory");
    __asm__ volatile("mov %%cr0,%0" : "=r"(cr0));
    cr0 |= UINT64_C(1) << 16;
    __asm__ volatile("mov %0,%%cr0" : : "r"(cr0) : "memory");
    cr4 &= ~(UINT64_C(1) << 7);
    __asm__ volatile("mov %0,%%cr4" : : "r"(cr4) : "memory");
    __asm__ volatile("mov %0,%%cr3" : : "r"((uintptr_t)tables->base) : "memory");
    __asm__ volatile("mov %%cr3,%0" : "=r"(cr3) : : "memory");
    return cr3 == (uintptr_t)tables->base ? 0 : -1;
}

static int
exercise_cpu_tables(uint64_t area)
{
    struct amd64_table_pointer gdtr = { AMD64_BOOTSTRAP_GDT_LIMIT, area };
    struct amd64_table_pointer idtr = { AMD64_BOOTSTRAP_IDT_LIMIT, area + SMOKE_PAGE_SIZE };
    struct amd64_table_pointer gdt_actual, idt_actual;
    uint16_t cs, ss;
    uint64_t value;
    smoke_install_cpu_tables(&gdtr, &idtr);
    __asm__ volatile("sgdt %0" : "=m"(gdt_actual));
    __asm__ volatile("sidt %0" : "=m"(idt_actual));
    __asm__ volatile("mov %%cs,%0" : "=r"(cs));
    __asm__ volatile("mov %%ss,%0" : "=r"(ss));
    if (gdt_actual.base != gdtr.base || gdt_actual.limit != gdtr.limit ||
        idt_actual.base != idtr.base || idt_actual.limit != idtr.limit ||
        cs != AMD64_BOOTSTRAP_CODE_SELECTOR || ss != AMD64_BOOTSTRAP_DATA_SELECTOR)
        return -1;
    /* Exercise one ordinary, local ring-0 software vector. No hardware
     * source is enabled; the handler returns via IRETQ. */
    __asm__ volatile("int %1" : "=a"(value) : "i"(SMOKE_LOCAL_VECTOR) : "memory", "cc");
    return value == SMOKE_INTERRUPT_COOKIE ? 0 : -1;
}

__attribute__((noreturn)) void
payload_entry(const struct smoke_handoff *info, uint64_t entry_sp, uint64_t entry_flags)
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
        !amd64_bootstrap_entry_valid(entry_sp, entry_flags, info->stack_base,
            SMOKE_STACK_PAGES * SMOKE_PAGE_SIZE) ||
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
    if (serial_write("\r\nMINIX AMD64 ELF64 PAYLOAD: NATIVE ENTRY ABI\r\n") != 0)
        halt();
    if (serial_write("\r\nMINIX AMD64 ELF64 PAYLOAD: OWNED STACK AND MAP\r\n") != 0)
        halt();
    uint64_t cpu_area = info->stack_base + SMOKE_STACK_PAGES * SMOKE_PAGE_SIZE;
    struct smoke_tables tables = {
        (void *)(uintptr_t)(cpu_area + SMOKE_CPU_TABLE_PAGES * SMOKE_PAGE_SIZE), 0
    };
    uint64_t self = (uintptr_t)&payload_entry;
    if (self < info->code_base || self - info->code_base >= SMOKE_PAGE_SIZE ||
        smoke_prepare_cpu_tables(cpu_area, info->code_base, (uintptr_t)&smoke_local_interrupt) != 0 ||
        smoke_build_tables(&tables, info->code_base, info->data_base) != 0 ||
        activate_private(info, &tables) != 0)
        halt();

    /* Check read-back of the current code and stack leaves; hardware may
     * have set accessed/dirty bits.  Do not probe a missing mapping. */
    uint64_t mask = AMD64_BOOTSTRAP_PTE_ADDR | AMD64_BOOTSTRAP_PTE_PRESENT | AMD64_BOOTSTRAP_PTE_WRITE | AMD64_BOOTSTRAP_PTE_NX;
    uint64_t stack_page;
    __asm__ volatile("mov %%rsp,%0" : "=r"(sp));
    stack_page = sp & ~(SMOKE_PAGE_SIZE - 1);
    if ((smoke_leaf(&tables, info->code_base) & mask) !=
            (info->code_base | AMD64_BOOTSTRAP_PTE_PRESENT) ||
        (smoke_leaf(&tables, stack_page) & mask) !=
            (stack_page | AMD64_BOOTSTRAP_PTE_PRESENT | AMD64_BOOTSTRAP_PTE_WRITE | AMD64_BOOTSTRAP_PTE_NX))
        halt();
    if (serial_write("\r\nMINIX AMD64 ELF64 PAYLOAD: PRIVATE PAGE TABLES ACTIVE\r\n") != 0 ||
        exercise_cpu_tables(cpu_area) != 0)
        halt();
    (void)serial_write("\r\nMINIX AMD64 ELF64 PAYLOAD: GDT IDT AND LOCAL INTERRUPT RETURN\r\n");
    halt();
}
