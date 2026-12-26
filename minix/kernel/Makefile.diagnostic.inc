# Common diagnostic inputs for the architecture's existing unpaged objects.
# Object membership, symbol namespacing and architecture assembly stay in
# the architecture fragment.
assert.o:	${NETBSDSRCDIR}/minix/lib/libsys/assert.c
stacktrace.o:	${NETBSDSRCDIR}/minix/lib/libsys/stacktrace.c
atoi.o:		${NETBSDSRCDIR}/minix/lib/libminc/atoi.c
printf.o:	${NETBSDSRCDIR}/sys/lib/libsa/printf.c
subr_prf.o:	${NETBSDSRCDIR}/sys/lib/libsa/subr_prf.c
.include "${NETBSDSRCDIR}/minix/lib/libminc/Makefile.printf.inc"
