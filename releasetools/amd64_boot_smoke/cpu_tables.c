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
    struct amd64_idt_gate *idt = (void *)(uintptr_t)(area + SMOKE_PAGE_SIZE);
    for (uint64_t i = 0; i < bytes / sizeof(uint64_t); ++i)
        gdt[i] = 0;
    amd64_bootstrap_gdt(gdt);
    amd64_bootstrap_interrupt_gate(&idt[SMOKE_LOCAL_VECTOR], handler);
    return 0;
}
