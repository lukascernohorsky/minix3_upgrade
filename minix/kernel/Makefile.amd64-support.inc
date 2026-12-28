# Kernel-safe AMD64 instances of existing MINIX/NetBSD support sources.
# Build these with the kernel's ABI flags (not a userland libminc/libsys
# archive): no red zone, SIMD or hosted startup/system call dependencies.
# Keep the ordinary i386 unpaged objects and userland library graph intact.
AMD64_SUPPORT_STRING=${NETBSDSRCDIR}/common/lib/libc/arch/x86_64/string
AMD64_SUPPORT_COMMON=${NETBSDSRCDIR}/common/lib/libc/string
AMD64_SUPPORT_LIBC=${NETBSDSRCDIR}/lib/libc/arch/x86_64/string
AMD64_SUPPORT_LIBSYS=${NETBSDSRCDIR}/minix/lib/libsys
AMD64_SUPPORT_LIBMINC=${NETBSDSRCDIR}/minix/lib/libminc
AMD64_SUPPORT_LIBSA=${NETBSDSRCDIR}/sys/lib/libsa
AMD64_SUPPORT_TIMERS=${NETBSDSRCDIR}/minix/lib/libtimers

# Same production implementations as the native libminc graph. The named
# source lists let the object/link test also verify the actual NBMake graph.
AMD64_SUPPORT_SRCS= \
    ${AMD64_SUPPORT_STRING}/memchr.S ${AMD64_SUPPORT_STRING}/memcmp.S \
    ${AMD64_SUPPORT_STRING}/memcpy.S ${AMD64_SUPPORT_STRING}/memmove.S \
    ${AMD64_SUPPORT_STRING}/memset.S ${AMD64_SUPPORT_STRING}/strlen.S \
    ${AMD64_SUPPORT_STRING}/strcat.S ${AMD64_SUPPORT_LIBC}/strncmp.S \
    ${AMD64_SUPPORT_COMMON}/strlcpy.c ${AMD64_SUPPORT_COMMON}/strlcat.c \
    ${AMD64_SUPPORT_COMMON}/strncpy.c \
    ${AMD64_SUPPORT_LIBMINC}/atoi.c ${AMD64_SUPPORT_LIBSA}/printf.c \
    ${AMD64_SUPPORT_LIBSA}/subr_prf.c ${AMD64_SUPPORT_LIBSYS}/assert.c \
    ${AMD64_SUPPORT_LIBSYS}/cpuavg.c ${AMD64_SUPPORT_LIBSYS}/arch/i386/get_randomness.c \
    ${AMD64_SUPPORT_TIMERS}/tmrs_set.c \
    ${AMD64_SUPPORT_TIMERS}/tmrs_clr.c ${AMD64_SUPPORT_TIMERS}/tmrs_exp.c

.for source in ${AMD64_SUPPORT_SRCS}
SRCS+= ${source:T}
.PATH: ${source:H}
${source:T:R}.o: ${source}
.endfor

# Match the existing libminc standalone formatter. Its only output sink is
# the real kernel kputc(); assertion failure uses the real kernel panic().
.include "${AMD64_SUPPORT_LIBMINC}/Makefile.printf.inc"
CPPFLAGS.strlcpy.c+= -D_LIBC
CPPFLAGS.strlcat.c+= -D_LIBC
CFLAGS+= -fno-builtin
