# Makefile for libmthread

LIB=	mthread

SRCS=	\
	allocate.c \
	attribute.c \
	condition.c \
	event.c \
	key.c \
	misc.c \
	mutex.c \
	pthread_compat.c \
	queue.c \
	rwlock.c \
	scheduler.c \

.if ${MACHINE_ARCH} == "x86_64"
.PATH: ${.CURDIR}/arch/x86_64
SRCS+= context.c switch.S
.endif

WARNS?=	4

CFLAGS+= -fno-builtin

.include <bsd.lib.mk>
