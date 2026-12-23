/* Standalone test payload, not a MINIX kernel or firmware service. */
#if !defined(__x86_64__) || !defined(__LP64__)
#error "amd64 smoke requires the native x86-64 LP64 compiler model"
#endif
#include "serial.h"
#include "payload_contract.h"
#include "private_paging.h"
#include "cpu_tables.h"
#include "bootstrap_entry_abi.h"
#include "bootstrap_cpu_features.h"
#include "bootstrap_memory_accounting.h"
#include <stddef.h>

static __attribute__((noreturn)) void
halt(void)
{
    for (;;) __asm__ volatile("hlt");
}


/* This experiment deliberately supports only ordinary four-level long-mode
 * paging in the isolated VM, with NX available and no PCID. */

static int
activate_private(const struct smoke_tables *tables)
{
    uint32_t lo, hi;
    uint64_t cr0, cr3, cr4;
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
    struct amd64_bootstrap_inventory inventory;
    struct amd64_bootstrap_owned_layout layout;
    __asm__ volatile("mov %%rsp,%0" : "=r"(sp));
    if (!info || info->magic != SMOKE_MAGIC ||
        info->data_base != (uintptr_t)info || info->reserved != 0 ||
        amd64_bootstrap_owned_layout(info->code_base, info->data_base, &layout) != 0 ||
        info->map_addr != layout.map_base || info->stack_base != layout.stack_base ||
        info->map_size == 0 || info->map_size > SMOKE_MAP_BYTES ||
        info->descriptor_size < sizeof(struct amd64_efi_memory_descriptor) ||
        info->descriptor_size % 8 != 0 ||
        info->map_size % info->descriptor_size != 0 ||
        info->descriptor_version != SMOKE_MEMORY_DESCRIPTOR_VERSION ||
        !amd64_bootstrap_entry_valid(entry_sp, entry_flags, info->stack_base,
            SMOKE_STACK_PAGES * SMOKE_PAGE_SIZE) ||
        sp < info->stack_base || sp >= layout.cpu_base)
        halt();
    if (amd64_bootstrap_inventory((const void *)(uintptr_t)info->map_addr,
        info->map_size, info->descriptor_size, info->code_base, SMOKE_PAGE_SIZE,
        info->data_base, SMOKE_DATA_PAGES * SMOKE_PAGE_SIZE, &inventory) != 0 ||
        !inventory.descriptor_count || !inventory.conventional_count ||
        !inventory.conventional_pages || !inventory.region_count)
        halt();
    if (serial_write("\r\nMINIX AMD64 ELF64 PAYLOAD: NATIVE ENTRY ABI\r\n") != 0)
        halt();
    if (serial_write("\r\nMINIX AMD64 ELF64 PAYLOAD: FIRMWARE MEMORY INVENTORY\r\n") != 0)
        halt();
    if (serial_write("\r\nMINIX AMD64 ELF64 PAYLOAD: NORMALIZED MEMORY REGIONS\r\n") != 0)
        halt();
    if (serial_write("\r\nMINIX AMD64 ELF64 PAYLOAD: OWNED REGION PLAN\r\n") != 0)
        halt();
    if (serial_write("\r\nMINIX AMD64 ELF64 PAYLOAD: OWNED STACK AND MAP\r\n") != 0)
        halt();
    struct amd64_bootstrap_cpu_features cpu;
    if (amd64_bootstrap_cpu_probe(&cpu) != 0 ||
        !amd64_bootstrap_cpu_range(&cpu, info->code_base, SMOKE_PAGE_SIZE) ||
        !amd64_bootstrap_cpu_range(&cpu, info->data_base, SMOKE_DATA_PAGES * SMOKE_PAGE_SIZE) ||
        serial_write("\r\nMINIX AMD64 ELF64 PAYLOAD: NATIVE CPU FEATURES\r\n") != 0)
        halt();
    struct amd64_bootstrap_memory_accounting accounting;
    if (amd64_bootstrap_memory_account(&inventory, cpu.physical_limit, &accounting) != 0 ||
        accounting.below_4g_pages + accounting.at_or_above_4g_pages != inventory.conventional_pages ||
        serial_write("\r\nMINIX AMD64 ELF64 PAYLOAD: PHYSICAL MEMORY ACCOUNTING\r\n") != 0)
        halt();
    uint64_t cpu_area = layout.cpu_base;
    struct smoke_tables tables = {
        (void *)(uintptr_t)layout.table_base, 0
    };
    uint64_t self = (uintptr_t)&payload_entry;
    if (self < info->code_base || self - info->code_base >= SMOKE_PAGE_SIZE ||
        smoke_prepare_cpu_tables(cpu_area, info->code_base, (uintptr_t)&smoke_local_interrupt) != 0 ||
        smoke_build_tables(&tables, info->code_base, info->data_base) != 0 ||
        activate_private(&tables) != 0)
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
