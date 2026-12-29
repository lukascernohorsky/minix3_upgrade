# Makefile for the AT disk driver (AT_WINI)
PROG=	at_wini
SRCS=	at_wini.c liveupdate.c dma_prdt.c ata_taskfile.c

DPADD+=	${LIBBLOCKDRIVER} ${LIBSYS} ${LIBTIMERS}
LDADD+=	-lblockdriver -lsys -ltimers

.include <minix.service.mk>
