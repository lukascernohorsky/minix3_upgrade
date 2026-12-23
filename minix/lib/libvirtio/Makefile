# Makefile for libvirtio
.include <bsd.own.mk>

CPPFLAGS+= -D_MINIX_SYSTEM

LIB=	virtio

SRCS=	virtio.c virtio_pci.c virtio_modern.c virtio_rng_core.c \
	virtio_console_core.c virtio_9p_core.c virtio_scsi_core.c \
	virtio_input_core.c virtio_gpu_core.c virtio_balloon_core.c \
	virtio_fs_core.c virtio_snd_core.c virtio_mem_core.c \
	virtio_pmem_core.c

.include <bsd.lib.mk>
