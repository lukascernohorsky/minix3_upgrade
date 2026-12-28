# Actual native AMD64 kernel objects. The full architecture remains
# deliberately fail-closed until native entry, active MMU and linker
# layout exist; object qualification may evaluate the real graph.
.if ${MINIX_AMD64_NATIVE_OBJECTS_ONLY:Uno} != "yes"
.error Native AMD64 kernel full link is not qualified (firmware application, active MMU, unresolved providers)
.endif
HERE=${.CURDIR}/arch/x86_64
CFLAGS+= -mcmodel=kernel -fno-pic -fno-pie -mno-red-zone -mno-mmx -mno-sse -mno-sse2
LDFLAGS+= -Wl,-z,max-page-size=0x1000,-z,common-page-size=0x1000
NATIVE_BOOT_VM=${NETBSDSRCDIR}/minix/servers/vm/arch/x86_64
.PATH: ${HERE} ${NATIVE_BOOT_VM}
CPPFLAGS+= -I${NATIVE_BOOT_VM} -I${NETBSDSRCDIR}/minix/servers/vm \
    -I${NETBSDSRCDIR}/lib/libc/include
SRCS+= native_platform.c native_cpu_tables.c native_user_return.c native_cpu_tables_activate.S
.PATH: ${HERE}/experimental
SRCS+= process.c pc.c native_clock.c native_context.c native_helpers.c native_stacktrace.c native_reset.c boot_memory.c boot_memory_publish.c native_cr3.c \
    native_vm_lookup.c arch_do_vmctl.c boot_vm.c boot_stack.c native_pre_entry.c native_entry.S native_kcall.S boot_copy.c \
    pt64_core.c pt64_vm_range.c pt64_vm_arena.c pt64_vm_boot_image.c
.include "${NETBSDSRCDIR}/minix/kernel/Makefile.procoffsets.inc"
