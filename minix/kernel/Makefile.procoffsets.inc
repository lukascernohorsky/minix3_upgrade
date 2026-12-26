# The existing i386 and ARM process-offset build rules are identical.
# Architecture-specific definitions remain in each architecture's .cf file.
klib.o mpx.o head.o: procoffsets.h

SRCS+= procoffsets.h

PROCOFFSETSCF=procoffsets.cf
PROCOFFSETS_INPUT?=${HERE}/${PROCOFFSETSCF}

.PATH: ${NETBSDSRCDIR}/minix/include/arch/${MACHINE_ARCH}/include

procoffsets.h: ${PROCOFFSETS_INPUT} kernel.h proc.h stackframe.h archtypes.h
procoffsets.h: ${NETBSDSRCDIR}/usr.bin/genassym/genassym.sh
procoffsets.h: ${NETBSDSRCDIR}/minix/kernel/Makefile.procoffsets.inc
# Kernel process layout depends on more than proc.h itself. Track its
# shared declarations and the existing architecture-specific headers.
.for header in config const cpulocals debug glo ipc ipc_filter priv profile proto smp spinlock type
procoffsets.h: ${NETBSDSRCDIR}/minix/kernel/${header}.h
.endfor
.for header in arch_proto arch_watchdog archconst
procoffsets.h: ${HERE}/include/${header}.h
.endfor
.if ${MACHINE_ARCH} == "i386"
procoffsets.h: ${HERE}/include/arch_smp.h
.endif
.for header in config const type ipc timers param com
procoffsets.h: ${NETBSDSRCDIR}/minix/include/minix/${header}.h
.endfor
procoffsets.h:
	${_MKTARGET_CREATE}
	@set -e; trap 'rm -f "$@.tmp"' 0; trap 'exit 1' 1 2 3 15; \
		${TOOL_GENASSYM} -- ${CC} ${CFLAGS:N-Wa,*} \
		${CPPFLAGS} ${PROF} ${${USE_BITCODE:Uno} == "yes":? -fno-lto:} \
		${GENASSYM_CPPFLAGS} < "${PROCOFFSETS_INPUT}" > "$@.tmp"; \
		test -s "$@.tmp"; test ! -d "$@"; mv -f "$@.tmp" "$@"
