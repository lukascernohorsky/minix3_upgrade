# Native amd64 MINIX libsys: qualified common counter arithmetic only.
# Kernel calibration, startup and hardware-specific services remain gated.
X86_LIBSYS_HERE=${.CURDIR}/arch/x86
.PATH: ${X86_LIBSYS_HERE}

SRCS+=	clock_core.c
