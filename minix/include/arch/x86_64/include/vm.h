#ifndef MINIX_AMD64_VM_H
#define MINIX_AMD64_VM_H

/* Four-level AMD64 paging geometry (not the i386 two-level ABI).
 * Actual physical width is established by CPUID at runtime.
 */
#define AMD64_PAGE_SIZE 4096
#define AMD64_VM_ENTRIES 512
#define AMD64_VM_PTE_SHIFT 12
#define AMD64_VM_PD_SHIFT 21
#define AMD64_VM_PDPT_SHIFT 30
#define AMD64_VM_PML4_SHIFT 39
#define AMD64_VM_INDEX_MASK 0x1ff
#define AMD64_VM_PFE_P 0x01
#define AMD64_VM_PFE_W 0x02
#define AMD64_VM_PFE_U 0x04
#define AMD64_VM_PFE_RSVD 0x08
#define AMD64_VM_PFE_I 0x10

#ifndef __ASSEMBLY__
#include <stdint.h>
#define AMD64_VM_INDEX(v, shift) (((uint64_t)(v) >> (shift)) & AMD64_VM_INDEX_MASK)
#endif
#endif
