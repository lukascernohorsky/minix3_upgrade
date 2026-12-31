PROG=	virtio_gpu
SRCS=	virtio_gpu.c
FILES=${PROG}.conf
FILESNAME=${PROG}
FILESDIR= /etc/system.conf.d

CPPFLAGS+= -I${NETBSDSRCDIR}/minix/lib/libvirtio
DPADD+=	${LIBCHARDRIVER} ${LIBSYS} ${LIBVIRTIO}
LDADD+=	-lchardriver -lsys -lvirtio

.include <minix.service.mk>
