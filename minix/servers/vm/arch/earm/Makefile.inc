.include <bsd.own.mk>

#Arch-specific sources
.PATH: ${.CURDIR}/arch/${MACHINE_ARCH}

# The old backend has architecture-specific two-level page tables.
VM_PAGETABLE_SRCS=pagetable.c
VM_PAGETABLE_SOURCE=${.CURDIR}/arch/legacy/pagetable.c
.PATH: ${.CURDIR}/arch/legacy
