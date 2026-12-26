# The existing i386 and ARM syscall source lists are identical. Keep
# architecture-specific definitions in each architecture's .cf file.
HERE=${NETBSDSRCDIR}/minix/lib/libc/arch/${ARCHSUBDIR}/sys
.PATH: ${HERE}
CF=${HERE}/ucontextoffsets.cf

INCS+=ucontextoffsets.h
ucontext.o: ucontextoffsets.h

SRCS+=   \
        __sigreturn.S \
        _do_kernel_call_intr.S \
        _ipc.S \
        brksize.S \
        ipc_minix_kerninfo.S \
        ucontext.S

ucontextoffsets.h: ${CF}
ucontextoffsets.h: ${NETBSDSRCDIR}/sys/sys/ucontext.h
ucontextoffsets.h: ${NETBSDSRCDIR}/sys/sys/errno.h
ucontextoffsets.h: ${NETBSDSRCDIR}/minix/include/minix/type.h
ucontextoffsets.h: ${NETBSDSRCDIR}/minix/include/arch/${MACHINE_ARCH}/include/stackframe.h
ucontextoffsets.h: ${NETBSDSRCDIR}/sys/arch/${MACHINE}/include/mcontext.h
.if ${MACHINE_CPU:U${MACHINE}} != ${MACHINE}
ucontextoffsets.h: ${NETBSDSRCDIR}/sys/arch/${MACHINE_CPU}/include/mcontext.h
.endif
ucontextoffsets.h: ${NETBSDSRCDIR}/usr.bin/genassym/genassym.sh
ucontextoffsets.h:
	${_MKTARGET_CREATE}
	@set -e; trap 'rm -f "$@.tmp"' 0; trap 'exit 1' 1 2 3 15; \
		${TOOL_GENASSYM} -- ${CC} ${CFLAGS:N-Wa,*} \
		${CPPFLAGS} ${PROF} ${GENASSYM_CPPFLAGS} < "${CF}" > "$@.tmp"; \
		test -s "$@.tmp"; mv -f "$@.tmp" "$@"
