HOSTPROGNAME=	${_TOOL_PREFIX}partition
HOST_SRCDIR=	minix/commands/partition

# Resolve machine/partition.h's shared MBR definition after host headers.
HOST_CPPFLAGS+= -idirafter ${.CURDIR}/../../minix/include

.include "${.CURDIR}/../Makefile.host"
