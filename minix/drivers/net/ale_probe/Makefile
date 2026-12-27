# Experimental diagnostic service, not an Ethernet interface.
PROG= ale_probe
SRCS= ale_probe.c ale_core.c ale_queue.c ale_tx_wire.c ale_rx_wire.c ale_dma_plan.c ale_dma_prepare.c ale_dma_backing.c

FILES=${PROG}.conf
FILESNAME=${PROG}
FILESDIR= /etc/system.conf.d

DPADD+= ${LIBSYS}
LDADD+= -lsys

.include <minix.service.mk>
