# Makefile for readclock 'driver'
PROG=	readclock.drv
SRCS+=	readclock.c forward.c forward.h

.if ${MACHINE_ARCH} == "x86_64"
.PATH: ${.CURDIR}/arch/i386
SRCS+= arch_readclock.c
CPPFLAGS+= -iquote ${NETBSDSRCDIR}/minix/include/arch/i386/include
.else
.include "arch/${MACHINE_ARCH}/Makefile.inc"
.endif

DPADD+= ${LIBSYS} ${LIBTIMERS}
LDADD+= -lsys -ltimers

CPPFLAGS+= -D_SYSTEM=1 -I${.CURDIR}

.include <minix.service.mk>
