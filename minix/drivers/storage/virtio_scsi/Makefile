PROG=	virtio_scsi
SRCS=	virtio_scsi.c

FILES=${PROG}.conf
FILESNAME=${PROG}
FILESDIR= /etc/system.conf.d

CPPFLAGS+= -I${NETBSDSRCDIR}/minix/lib/libvirtio
DPADD+=	${LIBBLOCKDRIVER} ${LIBSYS} ${LIBVIRTIO}
LDADD+=	-lblockdriver -lsys -lvirtio

.include <minix.service.mk>
