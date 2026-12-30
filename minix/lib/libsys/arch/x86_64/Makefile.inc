# Native amd64 MINIX libsys: qualified counter arithmetic and coarse delay.
# Kernel calibration, startup and hardware-specific services remain gated.
X86_LIBSYS_HERE=${.CURDIR}/arch/x86
.PATH: ${X86_LIBSYS_HERE}

SRCS+=	clock_core.c
# A conservative native delay through the ordinary kernel tick alarm;
# no unqualified TSC frequency or hardware timer calibration.
.PATH: ${.CURDIR}/arch/x86_64
SRCS+= delay.c spin.c

# The PC hardware driver IPC wrappers use the shared MINIX wire layout;
# the kernel still checks the caller's permissions and operation support.
.PATH: ${.CURDIR}/arch/i386
SRCS+= sys_in.c sys_out.c sys_voutb.c sys_readbios.c
