# Makefile for arch-dependent TTY code
.include <bsd.own.mk>

HERE=${.CURDIR}/arch/${MACHINE_ARCH}
.PATH:  ${HERE}

SRCS +=	console.c keyboard.c rs232.c

SRCS +=	gop_font.S
# The assembler uses its include search path for .incbin as well.
AFLAGS.gop_font.S+=	-Wa,-I,${NETBSDSRCDIR}
gop_font.o: ${NETBSDSRCDIR}/etc/fonts/cp437.fnt
