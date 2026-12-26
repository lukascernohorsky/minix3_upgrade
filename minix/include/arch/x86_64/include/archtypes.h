#ifndef _MINIX_AMD64_TYPES_H
#define _MINIX_AMD64_TYPES_H

#include <minix/sys_config.h>
#include <minix/type.h>
#include <machine/stackframe.h>
#include <machine/fpu.h>
#include <sys/stdint.h>
#include <stddef.h>

typedef uint64_t segdesc_t;
typedef uint32_t atomic_t;

/* Long mode retains 8-byte code/data GDT descriptors; TSS/LDT occupy
 * a 16-byte system descriptor. Interrupt gates are also 16 bytes. */
struct segdesc_s {
	uint16_t limit_low;
	uint16_t base_low;
	uint8_t base_middle;
	uint8_t access;
	uint8_t granularity;
	uint8_t base_high;
} __attribute__((packed));

struct system_segdesc_s {
	struct segdesc_s low;
	uint32_t base_upper;
	uint32_t reserved;
} __attribute__((packed));

struct gatedesc_s {
	uint16_t offset_low;
	uint16_t selector;
	uint8_t ist;
	uint8_t p_dpl_type;
	uint16_t offset_middle;
	uint32_t offset_high;
	uint32_t reserved;
} __attribute__((packed));

struct desctableptr_s {
	uint16_t limit;
	uint64_t base;
} __attribute__((packed));

typedef int amd64_gdt_entry_size[(sizeof(struct segdesc_s)==8) ? 1 : -1];
typedef int amd64_system_entry_size[(sizeof(struct system_segdesc_s)==16) ? 1 : -1];
typedef int amd64_idt_entry_size[(sizeof(struct gatedesc_s)==16) ? 1 : -1];
typedef int amd64_idt_high_offset[(offsetof(struct gatedesc_s,offset_high)==8) ? 1 : -1];
typedef int amd64_table_ptr_size[(sizeof(struct desctableptr_s)==10) ? 1 : -1];

/* Real native process address-space and context state. CR3 stores the
 * physical root; p_cr3_v maps 64-bit page-table entries. FS/GS bases
 * belong to this address space, not to the integer interrupt frame.
 * Trap-style values and context-switch activation are not defined here. */
typedef struct segframe {
	phys_bytes p_cr3;
	uint64_t *p_cr3_v;
	union fpu_state_u *fpu_state;
	uint64_t fs_base;
	uint64_t gs_base;
	int p_kern_trap_style;
} segframe_t;

/* Existing common CPU information interface; additional AMD64 CPUID
 * extensions belong in a separately versioned interface. */
struct cpu_info {
	uint8_t vendor;
	uint8_t family;
	uint8_t model;
	uint8_t stepping;
	uint32_t freq;
	uint32_t flags[2];
};

#endif /* _MINIX_AMD64_TYPES_H */
