#ifndef _MINIX_AMD64_DESCRIPTOR_H
#define _MINIX_AMD64_DESCRIPTOR_H

/* Machine descriptor formats shared by the native kernel and the
 * isolated EFI bootstrap. No MINIX IPC or process definitions required. */
#include <stdint.h>
#include <stddef.h>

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

#endif /* _MINIX_AMD64_DESCRIPTOR_H */
