# Actual native AMD64 kernel objects. The full architecture remains
# deliberately fail-closed until native entry, active MMU and linker
# layout exist; object qualification may evaluate the real graph.
.if ${MINIX_AMD64_NATIVE_OBJECTS_ONLY:Uno} != "yes"
.error Native AMD64 kernel full link is not qualified (entry, active MMU, linker layout)
.endif
HERE=${.CURDIR}/arch/x86_64
.PATH: ${HERE}
SRCS+= process.c pc.c boot_memory.c boot_memory_publish.c native_cr3.c \
    native_vm_lookup.c arch_do_vmctl.c
.include "${NETBSDSRCDIR}/minix/kernel/Makefile.procoffsets.inc"
