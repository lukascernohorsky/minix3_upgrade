/* Standalone test payload, not a MINIX kernel or firmware service. */
#if !defined(__x86_64__) || !defined(__LP64__)
#error "amd64 smoke requires the native x86-64 LP64 compiler model"
#endif
#include "serial.h"
#include "payload_contract.h"
#include "private_paging.h"
#include "cpu_tables.h"
#ifdef MINIX_NATIVE_TSS_SMOKE
#include "native_cpu_tables.h"
#ifdef MINIX_NATIVE_USER_SMOKE
#ifdef MINIX_BOOT_PAIR
extern void minix_amd64_user_entry_noerr(void) __attribute__((visibility("hidden")));
void boot_pair_prepare(uintptr_t, uintptr_t, uintptr_t, unsigned);
_Noreturn void boot_pair_start(uintptr_t);
#else
#include "user_entry.h"
#endif
#endif
#include <string.h>
#endif
#include "bootstrap_entry_abi.h"
#include "bootstrap_cpu_features.h"
#include "bootstrap_memory_accounting.h"
#ifdef MINIX_NATIVE_USER_SMOKE
#include "boot_memory.h"
#include "native_cr3.h"
#endif
#include <stddef.h>

/* Share the unchanged serial prefix and suffix to keep the one-page test
 * payload compact. A write failure still stops the caller. */
static __attribute__((noinline)) int
serial_marker(const char *body)
{
    if (serial_write("\r\nMINIX AMD64 ELF64 PAYLOAD: ") != 0 ||
        serial_write(body) != 0)
        return -1;
    return serial_write("\r\n");
}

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

#ifndef MINIX_NATIVE_TSS_SMOKE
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

#else
static int
prepare_native_cpu_tables(uint64_t area
#ifdef MINIX_NATIVE_USER_SMOKE
    , uint64_t irq_top
#endif
)
{
    _Static_assert(sizeof(struct amd64_native_gdt) <= 64, "GDT fits before TSS");
    _Static_assert(64 + sizeof(struct amd64_native_tss) <= SMOKE_PAGE_SIZE, "TSS fits in CPU page");
    _Static_assert(AMD64_NATIVE_IDT_ENTRIES * sizeof(struct gatedesc_s) == SMOKE_PAGE_SIZE, "IDT CPU page");
    struct amd64_native_gdt *gdt = (void *)(uintptr_t)area;
    struct amd64_native_tss *tss = (void *)(uintptr_t)(area + 64);
    struct gatedesc_s *idt = (void *)(uintptr_t)(area + SMOKE_PAGE_SIZE);
    uint64_t ist[AMD64_NATIVE_IST_ENTRIES];
    memset(ist, 0, sizeof(ist));
    memset(idt, 0, SMOKE_PAGE_SIZE);
#ifdef MINIX_BOOT_CORE
    extern void amd64_core_fault(void) __attribute__((visibility("hidden")));
    extern void amd64_core_irq0(void) __attribute__((visibility("hidden")));
    /* IST1 grows down into the lower half of the reserved setup stack. */
    ist[0] = area - 2*SMOKE_PAGE_SIZE;
    for (unsigned i = 0; i < 32; ++i)
        if (minix_amd64_native_interrupt_gate(&idt[i],
            (uintptr_t)&amd64_core_fault, 1, 0, 0)) return -1;
    if (minix_amd64_native_interrupt_gate(&idt[0x20],
        (uintptr_t)&amd64_core_irq0, 0, 0, 0)) return -1;
#endif
    if (minix_amd64_native_cpu_tables(gdt, tss, (uintptr_t)tss,
#ifdef MINIX_NATIVE_USER_SMOKE
        irq_top,
#else
        area,
#endif
        ist) != 0 ||
        minix_amd64_native_interrupt_gate(&idt[SMOKE_LOCAL_VECTOR],
            (uintptr_t)&smoke_local_interrupt, 0, 0, 0) != 0
#ifdef MINIX_NATIVE_USER_SMOKE
#ifdef MINIX_BOOT_PAIR
        || minix_amd64_native_interrupt_gate(&idt[0xf4],
            (uintptr_t)&minix_amd64_user_entry_noerr, 0, 3, 0) != 0
#else
        || minix_amd64_native_interrupt_gate(&idt[SMOKE_USER_VECTOR_FIRST],
            (uintptr_t)&smoke_user_first, 0, 3, 0) != 0
        || minix_amd64_native_interrupt_gate(&idt[SMOKE_USER_VECTOR_SECOND],
            (uintptr_t)&smoke_user_second, 0, 3, 0) != 0
#endif

#endif
        )
        return -1;
#ifdef MINIX_NATIVE_USER_SMOKE
    return serial_marker("CPL3 TSS PREPARED");
#else
    return serial_marker("OWNED MEMORY CPU TSS PREPARED");
#endif
}

static int
exercise_cpu_tables(uint64_t area
#ifdef MINIX_NATIVE_USER_SMOKE
    , uint64_t irq_top
#endif
)
{
    struct amd64_native_gdt *gdt = (void *)(uintptr_t)area;
    struct amd64_native_tss *tss = (void *)(uintptr_t)(area + 64);
    struct desctableptr_s gdtr, idtr, read_gdt, read_idt;
    uint16_t cs, ss;
    uint64_t value;
    if (minix_amd64_native_table_pointer(&gdtr, area, sizeof(*gdt)) != 0 ||
        minix_amd64_native_table_pointer(&idtr, area + SMOKE_PAGE_SIZE, SMOKE_PAGE_SIZE) != 0 ||
        minix_amd64_activate_cpu_tables(&gdtr, &idtr) != 0)
        return -1;
    if (
        minix_amd64_read_cpu_tables(&read_gdt, &read_idt) != AMD64_NATIVE_TSS)
        return -1;
    if (
        read_gdt.base != gdtr.base || read_gdt.limit != gdtr.limit ||
        read_idt.base != idtr.base || read_idt.limit != idtr.limit)
        return -1;
    if (
        ((volatile struct amd64_native_gdt *)gdt)->tss.low.access != 0x8b ||
        ((volatile struct amd64_native_tss *)tss)->rsp[0] !=
#ifdef MINIX_NATIVE_USER_SMOKE
        irq_top ||
#else
        area ||
#endif
        ((volatile struct amd64_native_tss *)tss)->iomap_base != sizeof(*tss))
        return -1;
    __asm__ volatile("mov %%cs,%0" : "=r"(cs));
    __asm__ volatile("mov %%ss,%0" : "=r"(ss));
    if (cs != AMD64_NATIVE_KCODE || ss != AMD64_NATIVE_KDATA ||
        serial_marker("TSS ACTIVE") != 0)
        return -1;
    __asm__ volatile("int %1" : "=a"(value) : "i"(SMOKE_LOCAL_VECTOR) : "memory", "cc");
    return value == SMOKE_INTERRUPT_COOKIE ? 0 : -1;
}
#endif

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
        info->descriptor_version != SMOKE_MEMORY_DESCRIPTOR_VERSION ||
        !amd64_bootstrap_entry_valid(entry_sp, entry_flags, info->stack_base,
            SMOKE_STACK_PAGES * SMOKE_PAGE_SIZE) ||
        sp < info->stack_base || sp >= layout.cpu_base)
        halt();
    /* The shared inventory checks map size, descriptor stride, offsets and
     * count before reading the known owned map. Keep that validation in
     * one place; region_count implies a nonempty conventional inventory. */
    if (amd64_bootstrap_inventory((const void *)(uintptr_t)info->map_addr,
        info->map_size, info->descriptor_size, info->code_base, SMOKE_CODE_BYTES,
        info->data_base, SMOKE_DATA_PAGES * SMOKE_PAGE_SIZE, &inventory) != 0 ||
        !inventory.region_count)
        halt();
    /* All five preceding invariants have been established. A packed,
     * NUL-separated literal preserves their exact order and avoids storing
     * relocated string pointers in the one-page payload. */
#ifndef MINIX_NATIVE_TSS_SMOKE
    const char *marker = "NATIVE ENTRY ABI\0"
        "FIRMWARE MEMORY INVENTORY\0"
        "NORMALIZED MEMORY REGIONS\0"
        "OWNED REGION PLAN\0"
        "OWNED STACK AND MAP";
    for (unsigned i = 0; i < 5; ++i) {
        if (serial_marker(marker) != 0)
            halt();
        while (*marker++)
            ;
    }
#endif
    struct amd64_bootstrap_cpu_features cpu;
    if (amd64_bootstrap_cpu_probe(&cpu) != 0 ||
        !amd64_bootstrap_cpu_range(&cpu, info->code_base, SMOKE_CODE_BYTES) ||
        !amd64_bootstrap_cpu_range(&cpu, info->data_base, SMOKE_DATA_PAGES * SMOKE_PAGE_SIZE)
#ifndef MINIX_NATIVE_TSS_SMOKE
        || serial_marker("NATIVE CPU FEATURES") != 0
#endif
        )
        halt();
#ifndef MINIX_NATIVE_TSS_SMOKE
    struct amd64_bootstrap_memory_accounting accounting;
    if (amd64_bootstrap_memory_account(&inventory, cpu.physical_limit, &accounting) != 0 ||
        accounting.below_4g_pages + accounting.at_or_above_4g_pages != inventory.conventional_pages ||
        !accounting.largest_region_pages ||
        accounting.largest_region_pages > inventory.conventional_pages ||
        serial_marker("PHYSICAL MEMORY ACCOUNTING") != 0)
        halt();
#endif
    uint64_t cpu_area = layout.cpu_base;
#ifdef MINIX_NATIVE_USER_SMOKE
    struct amd64_boot_memory_plan plan;
    const struct minix_amd64_boot_module mod = {info->code_base, info->code_base + SMOKE_CODE_BYTES};
    const struct amd64_boot_reservation occupied = {info->data_base, layout.data_end};
    if (amd64_boot_memory_plan(&inventory, cpu.physical_limit, &occupied, 1,
        &mod, 1, 0, &plan) != 0 || !plan.admitted_pages ||
        plan.admitted_pages + plan.high_pages + plan.withheld_low_pages != inventory.conventional_pages ||
        plan.modules[0].mod_start != mod.mod_start || plan.modules[0].mod_end != mod.mod_end ||
        !plan.map_count || plan.map_count > MINIX_AMD64_BOOT_MAX_RANGES)
        halt();
    for (size_t i = 0; i < plan.map_count; ++i) {
        const uint64_t base = plan.map[i].mm_base_addr, len = plan.map[i].mm_length;
        if (base < SMOKE_PAGE_SIZE || base >= MINIX_AMD64_BOOT_ALLOC_LIMIT ||
            !len || len > MINIX_AMD64_BOOT_ALLOC_LIMIT - base ||
            ((base | len) & (SMOKE_PAGE_SIZE - 1)) ||
            (base < mod.mod_end && mod.mod_start < base + len) ||
            (base < occupied.end && occupied.base < base + len))
            halt();
    }
    if (serial_marker("NATIVE BOOT MEMORY PLAN") != 0)
        halt();
#ifndef MINIX_BOOT_PAIR
    uint64_t user_code = layout.data_end - 3 * SMOKE_PAGE_SIZE;
    uint64_t user_stack_top = layout.data_end - SMOKE_PAGE_SIZE;
    uint64_t user_start = (uintptr_t)smoke_user_start;
    uint64_t user_end = (uintptr_t)smoke_user_end;
    uint64_t first = (uintptr_t)smoke_user_after_first;
    uint64_t second = (uintptr_t)smoke_user_after_second;
    if (user_start < info->code_base || user_end <= user_start ||
        user_end - info->code_base > SMOKE_CODE_BYTES ||
        user_end - user_start > SMOKE_PAGE_SIZE ||
        first <= user_start || second <= first || second >= user_end ||
        (uintptr_t)&smoke_user_first < info->code_base ||
        (uintptr_t)&smoke_user_first - info->code_base >= SMOKE_CODE_BYTES ||
        (uintptr_t)&smoke_user_second < info->code_base ||
        (uintptr_t)&smoke_user_second - info->code_base >= SMOKE_CODE_BYTES)
        halt();
    memset((void *)(uintptr_t)user_code, 0, 3 * SMOKE_PAGE_SIZE);
    for (uint64_t i = 0; i < user_end - user_start; ++i)
        ((volatile unsigned char *)(uintptr_t)user_code)[i] = smoke_user_start[i];
#endif
#endif
    struct smoke_tables tables = {
        (void *)(uintptr_t)layout.table_base, 0
    };
    uint64_t self = (uintptr_t)&payload_entry;
    if (self < info->code_base || self - info->code_base >= SMOKE_CODE_BYTES ||
#ifndef MINIX_NATIVE_TSS_SMOKE
        smoke_prepare_cpu_tables(cpu_area, info->code_base, (uintptr_t)&smoke_local_interrupt) != 0 ||
#else
        (uintptr_t)&smoke_local_interrupt < info->code_base ||
        (uintptr_t)&smoke_local_interrupt - info->code_base >= SMOKE_CODE_BYTES ||
        prepare_native_cpu_tables(cpu_area
#ifdef MINIX_NATIVE_USER_SMOKE
            , layout.data_end
#endif
        ) != 0 ||
#endif
        smoke_build_tables(&tables, info->code_base, info->data_base
#ifdef MINIX_NATIVE_TSS_SMOKE
            , SMOKE_CPU_NATIVE_TSS_RW
#endif
        ) != 0)
        halt();
#ifdef MINIX_NATIVE_USER_SMOKE
#ifdef MINIX_BOOT_PAIR
    uint64_t *alternate = tables.base + SMOKE_TABLE_PAGES/2 * AMD64_BOOTSTRAP_ENTRIES_PER_TABLE;
    struct smoke_tables peer = { alternate, 0 };
    if (smoke_build_tables(&peer, info->code_base, info->data_base,
        SMOKE_CPU_NATIVE_TSS_RW) != 0)
        halt();
    for (unsigned i = 0; i < SMOKE_CODE_PAGES; i++) {
        uint64_t page = info->code_base + i*SMOKE_PAGE_SIZE;
        uint64_t rx = page | AMD64_BOOTSTRAP_PTE_PRESENT;
#ifdef MINIX_BOOT_CORE
        if (i >= AMD64_CORE_RX_PAGES)
            rx |= AMD64_BOOTSTRAP_PTE_WRITE | AMD64_BOOTSTRAP_PTE_NX;
#endif
        if (smoke_leaf(&tables, page) != rx || smoke_leaf(&peer, page) != rx)
            halt();
    }
    for (unsigned i = 0; i < 6; i++) {
        uint64_t page = layout.data_end - (6-i)*SMOKE_PAGE_SIZE;
        if (!!(smoke_leaf(&tables, page) & AMD64_BOOTSTRAP_PTE_USER) != (i < 2) ||
            !!(smoke_leaf(&peer, page) & AMD64_BOOTSTRAP_PTE_USER) != (i == 2 || i == 3))
            halt();
    }
    boot_pair_prepare(layout.data_end, layout.table_base, (uintptr_t)alternate,
        cpu.physical_bits);
#else
    /* Both roots are reserved in the same owned arena. Share the immutable
     * lower-level tables only for this isolated switch/return exercise. */
    if (tables.used >= SMOKE_TABLE_PAGES)
        halt();
    uint64_t *alternate = tables.base + tables.used * AMD64_BOOTSTRAP_ENTRIES_PER_TABLE;
    for (size_t i = 0; i < AMD64_BOOTSTRAP_ENTRIES_PER_TABLE; ++i)
        alternate[i] = tables.base[i];
#endif

#endif
    if (activate_private(&tables) != 0)
        halt();
#ifdef MINIX_NATIVE_USER_SMOKE
    struct amd64_native_cr3_request selection = {
        (uintptr_t)tables.base, (uintptr_t)alternate,
        layout.table_base, layout.table_base + SMOKE_TABLE_PAGES * SMOKE_PAGE_SIZE,
        cpu.physical_bits
    };
    uint64_t selected;
    if (minix_amd64_cr3_switch(&selection) != AMD64_NATIVE_CR3_OK)
        halt();
    __asm__ volatile("mov %%cr3,%0" : "=r"(selected));
    if (selected != selection.next)
        halt();
    selection.previous = selection.next;
    selection.next = (uintptr_t)tables.base;
    if (minix_amd64_cr3_switch(&selection) != AMD64_NATIVE_CR3_OK)
        halt();
    __asm__ volatile("mov %%cr3,%0" : "=r"(selected));
    if (selected != selection.next || serial_marker("NATIVE CR3 ROOT SWITCH RETURN") != 0)
        halt();
#endif

    /* Check read-back of the current code and stack leaves; hardware may
     * have set accessed/dirty bits.  Do not probe a missing mapping. */
    uint64_t stack_page;
    __asm__ volatile("mov %%rsp,%0" : "=r"(sp));
    stack_page = sp & ~(SMOKE_PAGE_SIZE - 1);
    uint64_t mask = AMD64_BOOTSTRAP_PTE_ADDR | AMD64_BOOTSTRAP_PTE_PRESENT | AMD64_BOOTSTRAP_PTE_WRITE | AMD64_BOOTSTRAP_PTE_NX | UINT64_C(4);
    if ((smoke_leaf(&tables, info->code_base) & mask) !=
            (info->code_base | AMD64_BOOTSTRAP_PTE_PRESENT) ||
        (smoke_leaf(&tables, stack_page) & mask) !=
            (stack_page | AMD64_BOOTSTRAP_PTE_PRESENT | AMD64_BOOTSTRAP_PTE_WRITE | AMD64_BOOTSTRAP_PTE_NX))
        halt();
    if (serial_marker("PRIVATE PAGE TABLES ACTIVE") != 0 ||
        exercise_cpu_tables(cpu_area
#ifdef MINIX_NATIVE_USER_SMOKE
            , layout.data_end
#endif
        ) != 0)
        halt();
#ifdef MINIX_NATIVE_TSS_SMOKE
#ifdef MINIX_NATIVE_USER_SMOKE
    if ((smoke_leaf(&tables, info->code_base + SMOKE_PAGE_SIZE) & mask) !=
        ((info->code_base + SMOKE_PAGE_SIZE) | AMD64_BOOTSTRAP_PTE_PRESENT))
        halt();
#endif
    (void)serial_marker("TSS INTERRUPT RETURN");
#ifdef MINIX_NATIVE_USER_SMOKE
#ifdef MINIX_BOOT_PAIR
    if (serial_marker("TWO PRIVATE USER ROOTS") != 0)
        halt();
    boot_pair_start(layout.data_end);
#else
    if (smoke_enter_user(user_code, user_stack_top, layout.data_end,
        user_code + (first - user_start), user_code + (second - user_start)) != 0)
        halt();
    (void)serial_marker("CPL3 TSS STACK AND IRETQ RETURN");
#endif

#endif
#else
    (void)serial_marker("GDT IDT AND LOCAL INTERRUPT RETURN");
#endif
    halt();
}
