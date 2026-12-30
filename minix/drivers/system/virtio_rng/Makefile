# MINIX user-space VirtIO entropy driver
PROG=	virtio_rng
SRCS=	virtio_rng.c

FILES=${PROG}.conf
FILESNAME=${PROG}
FILESDIR= /etc/system.conf.d

CPPFLAGS+= -I${NETBSDSRCDIR}/minix/lib/libvirtio
DPADD+=	${LIBSYS} ${LIBVIRTIO}
LDADD+=	-lsys -lvirtio

.include <minix.service.mk>
