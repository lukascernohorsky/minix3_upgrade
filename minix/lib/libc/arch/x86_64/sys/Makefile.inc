# POSIX signal return for the full native MINIX libc, not libminc.
.PATH: ${NETBSDSRCDIR}/minix/lib/libc/arch/x86_64/sys
SRCS+= __sigreturn.S
