#ifndef MINIX_AMD64_SMOKE_CPU_TABLES_H
#define MINIX_AMD64_SMOKE_CPU_TABLES_H

/* One ring-0, local software interrupt in the isolated QEMU fixture. */
#define SMOKE_CODE_SELECTOR 0x08
#define SMOKE_DATA_SELECTOR 0x10
#define SMOKE_LOCAL_VECTOR 0xf1
#define SMOKE_INTERRUPT_COOKIE 0x4d494e4958494e54
#define SMOKE_GDT_LIMIT 23
#define SMOKE_IDT_LIMIT 4095
#ifndef __ASSEMBLER__
#include <stdint.h>
#include "payload_contract.h"

struct smoke_table_pointer {
    uint16_t limit;
    uint64_t base;
} __attribute__((packed));
struct smoke_idt_gate {
    uint16_t offset_low;
    uint16_t selector;
    uint8_t ist;
    uint8_t type_attr;
    uint16_t offset_mid;
    uint32_t offset_high;
    uint32_t reserved;
} __attribute__((packed));
_Static_assert(sizeof(struct smoke_table_pointer) == 10, "native descriptor pointer");
_Static_assert(sizeof(struct smoke_idt_gate) == 16, "native IDT gate");
int smoke_prepare_cpu_tables(uint64_t area, uint64_t code, uint64_t handler);
void smoke_install_cpu_tables(const struct smoke_table_pointer *, const struct smoke_table_pointer *);
__attribute__((visibility("hidden"))) void smoke_local_interrupt(void);
#endif
#endif
