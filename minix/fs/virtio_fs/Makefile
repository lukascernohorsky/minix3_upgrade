PROG=	virtio_fs
SRCS=	virtio_fs.c

FILES=${PROG}.conf
FILESNAME=${PROG}
FILESDIR= /etc/system.conf.d

CPPFLAGS+= -I${NETBSDSRCDIR}/minix/lib/libvirtio
DPADD+=	${LIBFSDRIVER} ${LIBSYS} ${LIBVIRTIO}
LDADD+=	-lfsdriver -lsys -lvirtio

.include <minix.service.mk>
