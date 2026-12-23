#ifndef MINIX_AMD64_BOOTSTRAP_TABLES_H
#define MINIX_AMD64_BOOTSTRAP_TABLES_H

/* Native long-mode descriptor formats, used by the experimental bootstrap.
 * These are not yet wired into the production kernel build. */
#define AMD64_BOOTSTRAP_CODE_SELECTOR 0x08
#define AMD64_BOOTSTRAP_DATA_SELECTOR 0x10
#define AMD64_BOOTSTRAP_GDT_LIMIT 23
#define AMD64_BOOTSTRAP_IDT_LIMIT 4095

#ifndef __ASSEMBLER__
#include <stddef.h>
#include <stdint.h>

struct amd64_table_pointer {
    uint16_t limit;
    uint64_t base;
} __attribute__((packed));

struct amd64_idt_gate {
    uint16_t offset_low;
    uint16_t selector;
    uint8_t ist;
    uint8_t type_attr;
    uint16_t offset_mid;
    uint32_t offset_high;
    uint32_t reserved;
} __attribute__((packed));

_Static_assert(sizeof(struct amd64_table_pointer) == 10, "native descriptor pointer");
_Static_assert(offsetof(struct amd64_table_pointer, base) == 2, "descriptor base offset");
_Static_assert(sizeof(struct amd64_idt_gate) == 16, "native IDT gate");
_Static_assert(offsetof(struct amd64_idt_gate, offset_high) == 8, "IDT offset high");
_Static_assert(offsetof(struct amd64_idt_gate, reserved) == 12, "IDT reserved offset");

/* Pure layout helpers, no installation or interrupt control. The caller
 * owns the descriptor storage and decides when it is safe to install. */
static inline void
amd64_bootstrap_gdt(uint64_t gdt[3])
{
    gdt[0] = 0;
    /* Long-mode ring-0 code and data with accessed bits already set. */
    gdt[1] = UINT64_C(0x00af9b000000ffff);
    gdt[2] = UINT64_C(0x00cf93000000ffff);
}

static inline void
amd64_bootstrap_interrupt_gate(struct amd64_idt_gate *gate, uint64_t entry)
{
    gate->offset_low = (uint16_t)entry;
    gate->selector = AMD64_BOOTSTRAP_CODE_SELECTOR;
    gate->ist = 0;
    gate->type_attr = 0x8e;
    gate->offset_mid = (uint16_t)(entry >> 16);
    gate->offset_high = (uint32_t)(entry >> 32);
    gate->reserved = 0;
}
#endif
#endif
