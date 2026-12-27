# Native amd64 MINIX libc machine helpers and kernel call gate.
C_HERE=${NETBSDSRCDIR}/minix/lib/libc/arch/${ARCHSUBDIR}
.PATH: ${C_HERE}

SRCS+=	cpu_helpers.c get_bp.S _do_kernel_call_intr.S _ipc.S brksize.S
