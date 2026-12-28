# Native kernel link is independent of the still-unqualified full release.
# All support code is compiled with the kernel ABI; no hosted archives.
HERE=${.CURDIR}/arch/x86_64
CFLAGS+= -mcmodel=kernel -fno-pic -fno-pie -mno-red-zone -fno-omit-frame-pointer -mno-mmx -mno-sse -mno-sse2
LDFLAGS+= -Wl,-z,max-page-size=0x1000,-z,common-page-size=0x1000
NATIVE_BOOT_VM=${NETBSDSRCDIR}/minix/servers/vm/arch/x86_64
.PATH: ${HERE} ${NATIVE_BOOT_VM} ${NETBSDSRCDIR}/minix/lib/libexec
CPPFLAGS+= -I${NATIVE_BOOT_VM} -I${NETBSDSRCDIR}/minix/servers/vm \
    -I${NETBSDSRCDIR}/lib/libc/include
SRCS+= native_platform.c native_cpu_tables.c native_user_return.c native_cpu_tables_activate.S
.PATH: ${HERE}/experimental
SRCS+= process.c pc.c native_clock.c native_context.c native_context_calls.c boot_memory.c boot_memory_publish.c native_cr3.c \
    native_vm_lookup.c arch_do_vmctl.c boot_vm.c boot_stack.c native_pre_entry.c native_entry.S native_kcall.S boot_copy.c \
    pt64_core.c pt64_vm_range.c pt64_vm_arena.c pt64_vm_boot_image.c exec_elf.c
.include "${NETBSDSRCDIR}/minix/kernel/Makefile.procoffsets.inc"
