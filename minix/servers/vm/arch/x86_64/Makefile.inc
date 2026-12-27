# Common x86 VM source path; MACHINE_ARCH selects the target directory.
.include "${.CURDIR}/arch/x86/Makefile.inc"

# The native four-level backend is deliberately not substituted with the
# legacy implementation; its actual source/storage remain required.
VM_PAGETABLE_SRCS=pagetable.c
VM_PAGETABLE_SOURCE=${.CURDIR}/arch/x86_64/pagetable.c

# Inactive four-level construction core; full pagetable.c and pt_storage.h
# are still required for the native VM service and active TLB lifecycle.
SRCS+= pt64_core.c pt64_vm_range.c pt64_vm_boot_image.c pt64_vm_arena.c pt64_vm_reservation.c
