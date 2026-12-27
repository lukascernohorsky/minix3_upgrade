#ifndef _PAGETABLE_H
#define _PAGETABLE_H 1

#include <machine/vm.h>

/* Logical flags passed by common VM code: never pass these values directly
 * to a hardware page table. Native execution permissions must be supplied
 * explicitly by the eventual VM backend/loader.
 */
#define PTF_READ 0u
#define PTF_PRESENT 1u
#define PTF_WRITE 2u
#define PTF_USER 4u
#define PTF_GLOBAL 8u
#define PTF_NOCACHE 16u
#define PTF_EXEC 32u
#define PTF_ALLFLAGS (PTF_PRESENT | PTF_WRITE | PTF_USER | PTF_GLOBAL | PTF_NOCACHE | PTF_EXEC)
#define VM_PAGE_SIZE AMD64_PAGE_SIZE

#define PFERR_NOPAGE(e) (!((e) & AMD64_VM_PFE_P))
#define PFERR_PROT(e) ((e) & AMD64_VM_PFE_P)
#define PFERR_WRITE(e) ((e) & AMD64_VM_PFE_W)
#define PFERR_READ(e) (!((e) & AMD64_VM_PFE_W))

#endif
