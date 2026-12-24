# Native amd64 MINIX libc machine helpers. No IPC entry or context code.
C_HERE=${NETBSDSRCDIR}/minix/lib/libc/arch/${ARCHSUBDIR}
.PATH: ${C_HERE}

SRCS+=	cpu_helpers.c get_bp.S
