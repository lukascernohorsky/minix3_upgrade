#ifndef MINIX_AMD64_NATIVE_CPU_TABLES_H
#define MINIX_AMD64_NATIVE_CPU_TABLES_H

#define AMD64_NATIVE_KCODE 0x08
#define AMD64_NATIVE_KDATA 0x10
#define AMD64_NATIVE_UDATA 0x1b
#define AMD64_NATIVE_UCODE 0x23
#define AMD64_NATIVE_TSS   0x28
#define AMD64_NATIVE_IDT_ENTRIES 256
#define AMD64_NATIVE_IST_ENTRIES 7

#ifndef __ASSEMBLER__
#include <machine/descriptor.h>
#include <stddef.h>
#include <stdint.h>

/* Long-mode hardware TSS, not the software process register frame.
 * No I/O permission bitmap is present; its offset is outside the limit. */
struct amd64_native_tss {
    uint32_t reserved0;
    uint64_t rsp[3];
    uint64_t reserved1;
    uint64_t ist[AMD64_NATIVE_IST_ENTRIES];
    uint64_t reserved2;
    uint16_t reserved3;
    uint16_t iomap_base;
} __attribute__((packed));

struct amd64_native_gdt {
    struct segdesc_s null_desc;
    struct segdesc_s kernel_code;
    struct segdesc_s kernel_data;
    struct segdesc_s user_data;
    struct segdesc_s user_code;
    struct system_segdesc_s tss;
} __attribute__((packed));

_Static_assert(sizeof(struct amd64_native_tss)==104, "native TSS size");
_Static_assert(offsetof(struct amd64_native_tss,rsp)==4, "TSS RSP0");
_Static_assert(offsetof(struct amd64_native_tss,ist)==36, "TSS IST1");
_Static_assert(offsetof(struct amd64_native_tss,iomap_base)==102, "TSS I/O map");
_Static_assert(sizeof(struct amd64_native_gdt)==56, "seven GDT slots");
_Static_assert(offsetof(struct amd64_native_gdt,kernel_code)==AMD64_NATIVE_KCODE, "kernel CS");
_Static_assert(offsetof(struct amd64_native_gdt,kernel_data)==AMD64_NATIVE_KDATA, "kernel DS");
_Static_assert(offsetof(struct amd64_native_gdt,user_data)==(AMD64_NATIVE_UDATA & ~3), "user DS");
_Static_assert(offsetof(struct amd64_native_gdt,user_code)==(AMD64_NATIVE_UCODE & ~3), "user CS");
_Static_assert(offsetof(struct amd64_native_gdt,tss)==AMD64_NATIVE_TSS, "TSS selector");

/* Pure constructors. The caller must allocate per-CPU storage, map and
 * protect the supplied TSS and stacks, validate their ownership, and
 * install real vector handlers before activating GDTR/IDTR/TR. No
 * privileged instructions or implicit descriptor installation here.
 * Zero IST entries mean unconfigured; nonzero stacks must be aligned. */
int minix_amd64_native_cpu_tables(struct amd64_native_gdt *,
    struct amd64_native_tss *, uint64_t tss_linear, uint64_t rsp0,
    const uint64_t ist[AMD64_NATIVE_IST_ENTRIES]);
int minix_amd64_native_interrupt_gate(struct gatedesc_s *,
    uint64_t entry, unsigned ist, unsigned dpl, int trap_gate);
int minix_amd64_native_table_pointer(struct desctableptr_s *,
    uint64_t base, unsigned bytes);
/* Privileged boundary for a later verified native bootstrap. Requires
 * the caller's validated mapped per-CPU storage and interrupts disabled.
 * read returns the task selector or -1; activation returns 0 or -1 for
 * rejected call preconditions, not recoverable CPU faults. */
int minix_amd64_activate_cpu_tables(const struct desctableptr_s *,
    const struct desctableptr_s *);
int minix_amd64_read_cpu_tables(struct desctableptr_s *,
    struct desctableptr_s *);
#endif
#endif
