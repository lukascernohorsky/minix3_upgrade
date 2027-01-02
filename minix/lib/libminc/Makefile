#
# Minimal libc for servers and drivers.
#

# LSC: TODO: Explaination of how this works
#.for f in \
#${f} ${f:C/\.o/.bc/}:	${NETBSDSRCDIR}//${f:C/\.o/.S/}
#OBJS+=	${f} ${f:C/\.o/.bc/}
#CLEANFILES+= ${f} ${f:C/\.o/.bc/}
#
#.if ${USE_BITCODE:Uno} == "yes"
#OBJS+=	${f:C/\.o/.bc/}
#CLEANFILES+= ${f:C/\.o/.bc/}
#.endif # ${USE_BITCODE:Uno} == "yes"

#.endfor

.include <bsd.own.mk>

LIB=		minc

MKPIC=		no # Never used as a dynamic library

LIBSADIR=	${NETBSDSRCDIR}/sys/lib/libsa
LIBSYSDIR=	${NETBSDSRCDIR}/minix/lib/libsys
LIBMINIXCDIR=	${NETBSDSRCDIR}/minix/lib/libc
LIBMINIXCARCHDIR= ${NETBSDSRCDIR}/minix/lib/libc/arch/${MACHINE_CPU}
LIBCDIR=	${NETBSDSRCDIR}/lib/libc
LIBCARCHDIR=	${LIBCDIR}/arch/${MACHINE_CPU}
LIBCOMMONCDIR=	${NETBSDSRCDIR}/common/lib/libc
LIBCOMMONCARCHDIR= ${LIBCOMMONCDIR}/arch/${MACHINE_CPU}

CPPFLAGS+=	-I${LIBCDIR}/include -I${LIBCDIR}
CPPFLAGS+=	-D_LIBMINC

CFLAGS+=	-fno-builtin

#
# Customized versions of libc functions.
#
SRCS+= atoi.c fputs.c _snprintf.c strtol.c
CPPFLAGS._snprintf.c+=	-I${LIBSADIR}

.if ${MACHINE_ARCH} == "x86_64"
# Native services run in userspace. Keep the shared byte conversion
# without importing standalone-only kernel ABI headers.
CPPFLAGS.strtol.c+=	-DBCS_ONLY
.else
CPPFLAGS.strtol.c+=	-D_STANDALONE
.endif
CPPFLAGS.strtol.c+=	-I${LIBCOMMONCDIR}/stdlib
CPPFLAGS.strtol.c+=	-I${NETBSDSRCDIR}/sys

########################################################################
#
# Functions imported from libsa (StandAlone)
#
.for f in \
	errno.o printf.o strerror.o subr_prf.o
${f} ${f:C/\.o/.bc/}:	${LIBSADIR}/${f:C/\.o/.c/}
${f} ${f:C/\.o/.go/}:	${LIBSADIR}/${f:C/\.o/.c/}
OBJS+=	${f}
CLEANFILES+= ${f}

.if ${USE_BITCODE:Uno} == "yes"
OBJS+=	${f:C/\.o/.bc/}
CLEANFILES+= ${f:C/\.o/.bc/}
.endif # ${USE_BITCODE:Uno} == "yes"
.endfor

CPPFLAGS.fslib.c+= -I${NETBSDSRCDIR}/minix/fs

# LSC: I would like not to have to copy te file, but I can't
#      have libsa appear first in the .PATH, for a lot of files
#      would be taken from there, which is not the intention ATM.
CPPFLAGS.strerror.c+= -I${LIBSADIR}

.include "Makefile.printf.inc"

########################################################################
#
# Imports from libsys
#
.for f in \
	kputc.o sys_diagctl.o
${f} ${f:C/\.o/.bc/}:	${LIBSYSDIR}/${f:C/\.o/.c/}
${f} ${f:C/\.o/.go/}:	${LIBSYSDIR}/${f:C/\.o/.c/}
OBJS+=	${f}
CLEANFILES+= ${f}

.if ${USE_BITCODE:Uno} == "yes"
OBJS+=	${f:C/\.o/.bc/}
CLEANFILES+= ${f:C/\.o/.bc/}
.endif # ${USE_BITCODE:Uno} == "yes"
.endfor

########################################################################
#
# Shared libc with userspace (/common/lib/libc)
#

.for f in \
	bswap64.o rb.o
${f} ${f:C/\.o/.bc/}:	${LIBCOMMONCDIR}/gen/${f:C/\.o/.c/}
${f} ${f:C/\.o/.go/}:	${LIBCOMMONCDIR}/gen/${f:C/\.o/.c/}
OBJS+=	${f}
CLEANFILES+= ${f}

.if ${USE_BITCODE:Uno} == "yes"
OBJS+=	${f:C/\.o/.bc/}
CLEANFILES+= ${f:C/\.o/.bc/}
.endif # ${USE_BITCODE:Uno} == "yes"
.endfor

CPPFLAGS.rb.c+=		-D_LIBC

.for f in \
	sha2.o
${f} ${f:C/\.o/.bc/}:	${LIBCOMMONCDIR}/hash/sha2/${f:C/\.o/.c/}
${f} ${f:C/\.o/.go/}:	${LIBCOMMONCDIR}/hash/sha2/${f:C/\.o/.c/}
OBJS+=	${f}
CLEANFILES+= ${f}

.if ${USE_BITCODE:Uno} == "yes"
OBJS+=	${f:C/\.o/.bc/}
CLEANFILES+= ${f:C/\.o/.bc/}
.endif # ${USE_BITCODE:Uno} == "yes"
.endfor

CPPFLAGS.sha2.c+=	-I${NETBSDSRCDIR}/sys

.for f in \
	ashrdi3.o divdi3.o lshrdi3.o moddi3.o \
	udivdi3.o umoddi3.o umodsi3.o udivsi3.o \
	udivmoddi4.o divsi3.o modsi3.o divmoddi4.o \
	divmodsi4.o udivmodsi4.o #qdivrem.o lshldi3.o 
${f} ${f:C/\.o/.bc/}:	${NETBSDSRCDIR}/sys/external/bsd/compiler_rt/dist/lib/builtins/${f:C/\.o/.c/}
${f} ${f:C/\.o/.go/}:	${NETBSDSRCDIR}/sys/external/bsd/compiler_rt/dist/lib/builtins/${f:C/\.o/.c/}
OBJS+=	${f}
CLEANFILES+= ${f}

COPTS+=  -Wno-missing-prototypes \
                -Wno-old-style-definition \
                -Wno-strict-prototypes \
                -Wno-uninitialized \
                -Wno-cast-qual



.if ${USE_BITCODE:Uno} == "yes"
OBJS+=	${f:C/\.o/.bc/}
CLEANFILES+= ${f:C/\.o/.bc/}
.endif # ${USE_BITCODE:Uno} == "yes"
.endfor

.for f in \
	random.o strtoul.o
${f} ${f:C/\.o/.bc/}:	${LIBCOMMONCDIR}/stdlib/${f:C/\.o/.c/}
${f} ${f:C/\.o/.go/}:	${LIBCOMMONCDIR}/stdlib/${f:C/\.o/.c/}
OBJS+=	${f}
CLEANFILES+= ${f}

.if ${USE_BITCODE:Uno} == "yes"
OBJS+=	${f:C/\.o/.bc/}
CLEANFILES+= ${f:C/\.o/.bc/}
.endif # ${USE_BITCODE:Uno} == "yes"
.endfor

.if ${MACHINE_ARCH} == "x86_64"
CPPFLAGS.strtoul.c+=	-DBCS_ONLY
.else
CPPFLAGS.strtoul.c+=	-D_STANDALONE
.endif
CPPFLAGS.strtoul.c+=	-I${NETBSDSRCDIR}/sys

.for f in \
	strcasecmp.o strcspn.o strncasecmp.o strnlen.o strlcat.o explicit_memset.o
${f} ${f:C/\.o/.bc/}:	${LIBCOMMONCDIR}/string/${f:C/\.o/.c/}
${f} ${f:C/\.o/.go/}:	${LIBCOMMONCDIR}/string/${f:C/\.o/.c/}
OBJS+=	${f}
CLEANFILES+= ${f}

.if ${USE_BITCODE:Uno} == "yes"
OBJS+=	${f:C/\.o/.bc/}
CLEANFILES+= ${f:C/\.o/.bc/}
.endif # ${USE_BITCODE:Uno} == "yes"
.endfor

########################################################################
#
# Functions imported directly from libc.
#

.include "${.CURDIR}/arch/${MACHINE_ARCH}/Makefile.libc.inc"

# This file is specifically generated
SRCS+= errlist.c

errlist.c: ${LIBCDIR}/gen/errlist.awk \
	   ${NETBSDSRCDIR}/sys/sys/errno.h
	${TOOL_CAT} ${NETBSDSRCDIR}/sys/sys/errno.h | ${TOOL_SED} 's/(_SIGN//' | ${TOOL_AWK} -f ${LIBCDIR}/gen/errlist.awk > ${.TARGET}
CLEANFILES+=	errlist.c

.for f in \
	_errno.o \
	getprogname.o setprogname.o execle.o sleep.o time.o \
	ctype_.o tolower_.o toupper_.o usleep.o waitpid.o sigsetops.o
${f} ${f:C/\.o/.bc/}:	${LIBCDIR}/gen/${f:C/\.o/.c/}
${f} ${f:C/\.o/.go/}:	${LIBCDIR}/gen/${f:C/\.o/.c/}
OBJS+=	${f}
CLEANFILES+= ${f}

.if ${USE_BITCODE:Uno} == "yes"
OBJS+=	${f:C/\.o/.bc/}
CLEANFILES+= ${f:C/\.o/.bc/}
.endif # ${USE_BITCODE:Uno} == "yes"
.endfor

CPPFLAGS.ctype_.c+= -I${LIBCDIR}/locale
CPPFLAGS.isctype.c+= -I${LIBCDIR}/locale
CPPFLAGS.tolower_.c+= -I${LIBCDIR}/locale
CPPFLAGS.toupper_.c+= -I${LIBCDIR}/locale

.for f in \
	read_tsc_64.o fslib.o itoa.o
${f} ${f:C/\.o/.bc/}:	${LIBMINIXCDIR}/gen/${f:C/\.o/.c/}
${f} ${f:C/\.o/.go/}:	${LIBMINIXCDIR}/gen/${f:C/\.o/.c/}
OBJS+=	${f}
CLEANFILES+= ${f}

.if ${USE_BITCODE:Uno} == "yes"
OBJS+=	${f:C/\.o/.bc/}
CLEANFILES+= ${f:C/\.o/.bc/}
.endif # ${USE_BITCODE:Uno} == "yes"
.endfor

.for f in \
	initfini.o stack_protector.o
${f} ${f:C/\.o/.bc/}:	${LIBCDIR}/misc/${f:C/\.o/.c/}
${f} ${f:C/\.o/.go/}:	${LIBCDIR}/misc/${f:C/\.o/.c/}
OBJS+=	${f}
CLEANFILES+= ${f}

.if ${USE_BITCODE:Uno} == "yes"
OBJS+=	${f:C/\.o/.bc/}
CLEANFILES+= ${f:C/\.o/.bc/}
.endif # ${USE_BITCODE:Uno} == "yes"
.endfor

CPPFLAGS.stack_protector.c+= -Dxprintf=printf

.if ${MACHINE_ARCH} == "x86_64"
# Compilers can emit checked string operations even in a service build.
# Use the actual libc implementation and its real termination dependency.
strcat_chk.o strcat_chk.bc strcat_chk.go: ${LIBCDIR}/ssp/strcat_chk.c
strcpy_chk.o strcpy_chk.bc strcpy_chk.go: ${LIBCDIR}/ssp/strcpy_chk.c
memmove_chk.o memmove_chk.bc memmove_chk.go: ${LIBCDIR}/ssp/memmove_chk.c
memcpy_chk.o memcpy_chk.bc memcpy_chk.go: ${LIBCDIR}/ssp/memcpy_chk.c
_exit.o _exit.bc _exit.go: ${LIBMINIXCDIR}/sys/_exit.c
OBJS+= strcat_chk.o strcpy_chk.o memmove_chk.o memcpy_chk.o _exit.o
CLEANFILES+= strcat_chk.o strcpy_chk.o memmove_chk.o memcpy_chk.o _exit.o
.if ${USE_BITCODE:Uno} == "yes"
OBJS+= strcat_chk.bc strcpy_chk.bc memmove_chk.bc memcpy_chk.bc _exit.bc
CLEANFILES+= strcat_chk.bc strcpy_chk.bc memmove_chk.bc memcpy_chk.bc _exit.bc
.endif
.endif

.for f in \
	regcomp.o regerror.o regexec.o regfree.o
${f} ${f:C/\.o/.bc/}:	${LIBCDIR}/regex/${f:C/\.o/.c/}
${f} ${f:C/\.o/.go/}:	${LIBCDIR}/regex/${f:C/\.o/.c/}
OBJS+=	${f}
CLEANFILES+= ${f}

.if ${USE_BITCODE:Uno} == "yes"
OBJS+=	${f:C/\.o/.bc/}
CLEANFILES+= ${f:C/\.o/.bc/}
.endif # ${USE_BITCODE:Uno} == "yes"
.endfor

.for f in \
	abort.o atexit.o _env.o exit.o getenv.o \
	ldiv.o malloc.o setenv.o \
	reallocarr.o reallocarray.o _rand48.o lrand48.o srand48.o
${f} ${f:C/\.o/.bc/}:	${LIBCDIR}/stdlib/${f:C/\.o/.c/}
${f} ${f:C/\.o/.go/}:	${LIBCDIR}/stdlib/${f:C/\.o/.c/}
OBJS+=	${f}
CLEANFILES+= ${f}

.if ${USE_BITCODE:Uno} == "yes"
OBJS+=	${f:C/\.o/.bc/}
CLEANFILES+= ${f:C/\.o/.bc/}
.endif # ${USE_BITCODE:Uno} == "yes"

# LSC FIXME: Try to get this out of the loop
CPPFLAGS.${i}+=	-I${LIBCDIR}/stdlib
.endfor

CPPFLAGS.malloc.c+= -D_LIBSYS
# Avoid magic instrumentation of the malloc data variables, since the heap is
# reconstructed upon state transfer. We do need to instrument the malloc
# functions, since we need to hook their mmap/munmap calls.
SECTIONIFY.malloc.c+= -sectionify-no-override \
	-sectionify-data-section-map=.*/magic_malloc_data

.for f in \
	strdup.o
${f} ${f:C/\.o/.bc/}:	${LIBCDIR}/string/${f:C/\.o/.c/}
${f} ${f:C/\.o/.go/}:	${LIBCDIR}/string/${f:C/\.o/.c/}
OBJS+=	${f}
CLEANFILES+= ${f}

.if ${USE_BITCODE:Uno} == "yes"
OBJS+=	${f:C/\.o/.bc/}
CLEANFILES+= ${f:C/\.o/.bc/}
.endif # ${USE_BITCODE:Uno} == "yes"
.endfor

.for f in \
	access.o brk.o close.o environ.o execve.o fork.o fsync.o \
	getgid.o getpid.o geteuid.o getuid.o gettimeofday.o getvfsstat.o \
	init.o kernel_utils.o kill.o link.o loadname.o lseek.o _mcontext.o \
	minix_rs.o mknod.o mmap.o nanosleep.o open.o pread.o pwrite.o read.o \
	sbrk.o select.o setuid.o sigprocmask.o stack_utils.o \
	stat.o stime.o svrctl.o syscall.o __sysctl.o _ucontext.o umask.o \
	unlink.o wait4.o write.o
${f} ${f:C/\.o/.bc/}:	${LIBMINIXCDIR}/sys/${f:C/\.o/.c/}
${f} ${f:C/\.o/.go/}:	${LIBMINIXCDIR}/sys/${f:C/\.o/.c/}
OBJS+=	${f}
CLEANFILES+= ${f}

.if ${USE_BITCODE:Uno} == "yes"
OBJS+=	${f:C/\.o/.bc/}
CLEANFILES+= ${f:C/\.o/.bc/}
.endif # ${USE_BITCODE:Uno} == "yes"
.endfor

.if ${MACHINE_ARCH} == "x86_64"
# The native machine fragment supplies brksize, the kernel-call gate and
# _ipc.S (including ipc_minix_kerninfo). Preserve the outstanding native
# ucontext prerequisite instead of duplicating those machine objects.
MINC_ARCH_SYS_OBJECTS=ucontext.o
.else
MINC_ARCH_SYS_OBJECTS=brksize.o _do_kernel_call_intr.o ipc_minix_kerninfo.o _ipc.o ucontext.o
.endif
.for f in ${MINC_ARCH_SYS_OBJECTS}
${f} ${f:C/\.o/.bc/}:	${LIBMINIXCARCHDIR}/sys/${f:C/\.o/.S/}
${f} ${f:C/\.o/.go/}:	${LIBMINIXCARCHDIR}/sys/${f:C/\.o/.S/}
OBJS+=	${f}
CLEANFILES+= ${f}

.if ${USE_BITCODE:Uno} == "yes"
OBJS+=	${f:C/\.o/.bc/}
CLEANFILES+= ${f:C/\.o/.bc/}
.endif # ${USE_BITCODE:Uno} == "yes"
.endfor

.for f in \
	localtime.o
${f} ${f:C/\.o/.bc/}:	${LIBCDIR}/time/${f:C/\.o/.c/}
${f} ${f:C/\.o/.go/}:	${LIBCDIR}/time/${f:C/\.o/.c/}
OBJS+=	${f}
CLEANFILES+= ${f}

.if ${USE_BITCODE:Uno} == "yes"
OBJS+=	${f:C/\.o/.bc/}
CLEANFILES+= ${f:C/\.o/.bc/}
.endif # ${USE_BITCODE:Uno} == "yes"
.endfor

ARCHSUBDIR=${MACHINE_CPU}
.include "${NETBSDSRCDIR}/minix/lib/libc/arch/${MACHINE_CPU}/Makefile.inc"

.include <bsd.lib.mk>

# MINIX3: netbsd-11 _env.c includes "csu-common.h" (environ/__progname
# common symbols moved out of _env.c in netbsd-11); libminc imports _env.o
# from lib/libc/stdlib but lacks the csu include path that libc has.
CPPFLAGS._env.c+= -I${NETBSDSRCDIR}/lib/csu/common

# MINIX3: netbsd-11 moved environ/__progname/__ps_strings common symbols to
# lib/csu/common/csu-common.h; several imported sources include it
# (_env.c, getprogname.c, setprogname.c, ...). Global include path for all
# imported libc sources — csu-common.h contains only extern declarations,
# so this cannot break anything.
CPPFLAGS+= -I${NETBSDSRCDIR}/lib/csu/common

# MINIX3: netbsd-11 regcomp.c (v1.49) calls reallocarray() at six places
# (allocset, CHadd, CHaddrange, CHaddtype, enlarge, stripsnug). The host
# include/stdlib.h (still v1.115) declares it only under _OPENBSD_SOURCE;
# upstream netbsd-11 stdlib.h (v1.130) also under _NETBSD_SOURCE. The libc
# build never noticed because lib/libc/Makefile.inc sets NOGCCERROR for
# __MINIX (no -Werror); libminc builds with -Werror. Same approach as
# reallocarray.c itself: "#define _OPENBSD_SOURCE".
CPPFLAGS.regcomp.c+= -D_OPENBSD_SOURCE
