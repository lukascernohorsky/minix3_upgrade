# Makefile for VM server
.include <bsd.own.mk>

PROG=	vm
SRCS=	main.c alloc.c utility.c exit.c fork.c break.c \
	mmap.c slaballoc.c region.c pagefaults.c ${VM_PAGETABLE_SRCS} \
	rs.c pb.c regionavl.c \
	mem_anon.c mem_directphys.c mem_anon_contig.c mem_shared.c	\
	mem_cache.c cache.c vfs.c mem_file.c fdref.c acl.c \
	dma_lease.c dma_lease_vm.c phys_owner.c

.if ${MACHINE_ARCH} == "earm"
LDFLAGS+= -T ${.CURDIR}/arch/${MACHINE_ARCH}/vm.lds
.endif

.if ${MKPAE:Uno} != "no"
CPPFLAGS+= -DPAE=1
.endif

DPADD+=	${LIBSYS} ${LIBEXEC}
LDADD+=	-lsys -lexec

CPPFLAGS+= -I${.CURDIR} -I${.CURDIR}/arch/${MACHINE_ARCH}
CPPFLAGS+= -I${NETBSDSRCDIR}/minix

# For all other services, magic instrumentation involves instrumenting the
# libc malloc code, hooking its nested mmap/munmap calls, and ignoring its
# data. For VM, we need to do the exact opposite, since for VM, the malloc
# state is transferred as is. Thus, if the magic pass is enabled, tell it
# to skip the regular malloc instrumentation features.
MAGICFLAGS= -magic-disable-mem-functions -magic-disable-malloc-skip

.include "arch/${MACHINE_ARCH}/Makefile.inc"
.include <minix.service.mk>

# Require the exact architecture-selected production source, even before
# an implicit suffix rule can resolve an object. Leave the default target
# established by minix.service.mk unchanged.
pagetable.o: ${VM_PAGETABLE_SOURCE}
.if ${MACHINE_ARCH} == "x86_64"
pt64_core.o: ${.CURDIR}/arch/x86_64/pt64_core.c
pt64_vm_range.o: ${.CURDIR}/arch/x86_64/pt64_vm_range.c
pt64_vm_boot_image.o: ${.CURDIR}/arch/x86_64/pt64_vm_boot_image.c
.endif
