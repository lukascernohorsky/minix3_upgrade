/* Test-only GDT and one present, ring-0 software-interrupt IDT gate. */
#include "cpu_tables.h"

int
smoke_prepare_cpu_tables(uint64_t area, uint64_t code, uint64_t handler)
{
    const uint64_t align_mask = SMOKE_PAGE_SIZE - 1;
    const uint64_t bytes = SMOKE_CPU_TABLE_PAGES * SMOKE_PAGE_SIZE;
    if (!area || !code || (area & align_mask) || (code & align_mask) ||
        area > UINT64_MAX - bytes || code > UINT64_MAX - SMOKE_PAGE_SIZE ||
        (area < code + SMOKE_PAGE_SIZE && code < area + bytes) ||
        handler < code || handler - code >= SMOKE_PAGE_SIZE)
        return -1;
    uint64_t *gdt = (void *)(uintptr_t)area;
    struct smoke_idt_gate *idt = (void *)(uintptr_t)(area + SMOKE_PAGE_SIZE);
    for (uint64_t i = 0; i < bytes / sizeof(uint64_t); ++i)
        gdt[i] = 0;
    /* Set the accessed bit before these pages become read-only. */
    gdt[1] = UINT64_C(0x00af9b000000ffff);
    gdt[2] = UINT64_C(0x00cf93000000ffff);
    idt[SMOKE_LOCAL_VECTOR].offset_low = (uint16_t)handler;
    idt[SMOKE_LOCAL_VECTOR].selector = SMOKE_CODE_SELECTOR;
    idt[SMOKE_LOCAL_VECTOR].type_attr = 0x8e; /* present DPL0 interrupt gate */
    idt[SMOKE_LOCAL_VECTOR].offset_mid = (uint16_t)(handler >> 16);
    idt[SMOKE_LOCAL_VECTOR].offset_high = (uint32_t)(handler >> 32);
    return 0;
}
