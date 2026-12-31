# Experimental user-space single-port VirtIO console
PROG=	virtio_console
SRCS=	virtio_console.c

FILES=${PROG}.conf
FILESNAME=${PROG}
FILESDIR= /etc/system.conf.d

CPPFLAGS+= -I${NETBSDSRCDIR}/minix/lib/libvirtio
DPADD+=	${LIBCHARDRIVER} ${LIBSYS} ${LIBVIRTIO}
LDADD+=	-lchardriver -lsys -lvirtio

.include <minix.service.mk>
