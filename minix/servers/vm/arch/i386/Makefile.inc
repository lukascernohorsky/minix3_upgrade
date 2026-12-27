# Common x86 VM source path; MACHINE_ARCH selects the target directory.
.include "${.CURDIR}/arch/x86/Makefile.inc"

# The old backend has architecture-specific two-level page tables.
VM_PAGETABLE_SRCS=pagetable.c
VM_PAGETABLE_SOURCE=${.CURDIR}/arch/legacy/pagetable.c
.PATH: ${.CURDIR}/arch/legacy
