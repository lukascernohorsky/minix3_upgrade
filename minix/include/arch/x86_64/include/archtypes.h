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

#include <machine/descriptor.h>

/* Real native process address-space and context state. CR3 stores the
 * physical root; p_cr3_v is an admitted kernel-private table alias. FS/GS bases
 * belong to this address space, not to the integer interrupt frame.
 * Trap-style values and context-switch activation are not defined here. */
typedef struct segframe {
	phys_bytes p_cr3;
	uint64_t *p_cr3_v;
	size_t p_cr3_pages;
	unsigned p_cr3_phys_bits;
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
