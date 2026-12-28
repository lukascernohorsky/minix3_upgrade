# Makefile for kernel
.include <bsd.own.mk>

PROG=		kernel
BINDIR=		/usr/sbin
MAN=

.if ${MACHINE_ARCH} == "earm" && ${MKLLVM:Uno} == "yes"
# BJG - problems with optimisation of the kernel by llvm 
DBG=-O0
.endif

.include "arch/${MACHINE_ARCH}/Makefile.inc"
.if ${MACHINE_ARCH} == "x86_64"
.include "Makefile.amd64-support.inc"
.endif

SRCS+=	clock.c cpulocals.c interrupt.c main.c proc.c system.c \
	table.c utility.c usermapped_data.c

LINKERSCRIPT= ${.CURDIR}/arch/${MACHINE_ARCH}/kernel.lds
.if ${MACHINE_ARCH} == "x86_64"
# No CRT or hosted libc dependency: native entry and support are kernel
# objects. Include every object in the real final link, not only reachable
# test sections. Keep the other architectures' linker graph unchanged.
LIBCRT0=
LIBCRTI=
LIBCRTBEGIN=
LIBCRTEND=
LIBC=
DPADD+= ${LINKERSCRIPT}
kernel: ${OBJS} ${LINKERSCRIPT}
	${_MKTARGET_LINK}
	${LD} -m elf_x86_64 -z max-page-size=4096 --no-undefined --fatal-warnings \
	    -T ${LINKERSCRIPT} ${OBJS} -o ${.TARGET}
.else
LDADD+=	-ltimers -lsys -lexec
DPADD+=	${LIBTIMERS} ${LIBEXEC} ${LINKERSCRIPT}
.endif

.if ${HAVE_GOLD:U} != ""
CFLAGS+= -fno-common
.endif
LDFLAGS+= -T ${LINKERSCRIPT}
LDFLAGS+= -nostdlib -L${DESTDIR}/usr/lib
CFLAGS += -fno-stack-protector

CPPFLAGS+= -D__kernel__ 

# kernel headers are always called through kernel/*.h
CPPFLAGS+= -I${NETBSDSRCDIR}/minix

# kernel headers are always called through kernel/*.h, this
# time for generated headers, during cross compilation
CPPFLAGS+= -I${.OBJDIR}/..

# Machine-dependent headers, order is important! 
CPPFLAGS+= -I${.CURDIR}/arch/${MACHINE_ARCH}
CPPFLAGS+= -I${.CURDIR}/arch/${MACHINE_ARCH}/include
CPPFLAGS+= -I${.CURDIR}/arch/${MACHINE_ARCH}/bsp/include
CPPFLAGS+= -I${NETBSDSRCDIR}/minix/include/arch/${MACHINE_ARCH}/include

.include "system/Makefile.inc"

.if ${MACHINE_ARCH} != "x86_64" && ${MKPAE:Uno} != "no"
CPPFLAGS+= -DPAE=1
.endif

.ifdef CONFIG_SMP
SRCS+= smp.c
.endif

.if ${USE_WATCHDOG} != "no"
SRCS+= watchdog.c
CPPFLAGS+= -DUSE_WATCHDOG=1
.endif

# Extra debugging routines
.if ${USE_SYSDEBUG} != "no"
SRCS+= 	debug.c
CPPFLAGS+= -DUSE_SYSDEBUG=1
.endif

# These come last, so the profiling buffer is at the end of the data segment
SRCS+= profile.c do_sprofile.c

.if ${USE_LIVEUPDATE} != "no"
CPPFLAGS+= -DUSE_UPDATE=1
.endif

CLEANFILES+=extracted-errno.h extracted-mfield.h extracted-mtype.h procoffsets.h
CLEANFILES+=extracted-errno.h.tmp extracted-mfield.h.tmp extracted-mtype.h.tmp

debug.o debug.d: extracted-errno.h extracted-mfield.h extracted-mtype.h

# Enumerate the same recursive directories and C sources as the production
# generator. Directory prerequisites also capture added/removed entries.
EXTRACT_MFIELD_INPUTS!= find "${NETBSDSRCDIR}/minix/lib/libc/sys" \
	"${NETBSDSRCDIR}/minix/lib/libsys" \( -type d -o \( -type f -name '*.c' \) \) -print \
	|| echo __MINIX_MFIELD_INPUT_ERROR__
.if empty(EXTRACT_MFIELD_INPUTS) || !empty(EXTRACT_MFIELD_INPUTS:M__MINIX_MFIELD_INPUT_ERROR__)
.error Could not enumerate kernel diagnostic header inputs
.endif

extracted-errno.h: ${NETBSDSRCDIR}/sys/sys/errno.h
extracted-mfield.h: ${EXTRACT_MFIELD_INPUTS}
extracted-mtype.h: ${NETBSDSRCDIR}/minix/include/minix/com.h \
	${NETBSDSRCDIR}/minix/include/minix/callnr.h

.for header in errno mfield mtype
extracted-${header}.h: extract-${header}.sh
	${_MKTARGET_CREATE}
	@set -e; temp="${.TARGET}.tmp"; trap 'rm -f "$$temp"' 0; \
	    (cd "${.CURDIR}" && ${HOST_SH} extract-${header}.sh) > "$$temp"; \
	    test -s "$$temp"; mv -f "$$temp" "${.TARGET}"
.endfor

.if ${USE_BITCODE:Uno} == "yes"
# dcvmoole: this is a copy of the "${_P}: ${_P}.bcl.o" block from bsd.prog.mk,
# with two changes: 1) ${OBJS} is added so as to link in objects that have not
# been compiled with bitcode, and 2) we are directly loading the gold plugin
# rather than through ${BITCODE_LD_FLAGS_2ND.kernel}, because LLVMgold will
# not load libLTO when no LTO can be performed (due to the non- bitcode
# objects), causing it to fail on unrecognized -disable-opt/-disable-inlining
# options.  At least I think that's what's going on?  I'm no expert here..
kernel: kernel.bcl.o
	${_MKTARGET_LINK}
	${_CCLINK.kernel} \
		${_LDFLAGS.kernel} \
		-L${DESTDIR}/usr/lib \
		${_LDSTATIC.kernel} -o ${.TARGET} \
		${.TARGET}.bcl.o ${OBJS} ${_PROGLDOPTS} ${_LDADD.kernel} \
		-Wl,-plugin=${GOLD_PLUGIN} \
		-Wl,--allow-multiple-definition
.endif

# Disable magic and ASR passes for the kernel.
USE_MAGIC=no

# Disable coverage profiling for the kernel, at least for now.
MKCOVERAGE=no

.include <minix.service.mk>
