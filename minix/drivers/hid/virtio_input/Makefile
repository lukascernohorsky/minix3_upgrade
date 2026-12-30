PROG=	virtio_input
SRCS=	virtio_input.c
FILES=${PROG}.conf
FILESNAME=${PROG}
FILESDIR= /etc/system.conf.d

CPPFLAGS+= -I${NETBSDSRCDIR}/minix/lib/libvirtio
DPADD+=	${LIBINPUTDRIVER} ${LIBSYS} ${LIBVIRTIO}
LDADD+=	-linputdriver -lsys -lvirtio

.include <minix.service.mk>
