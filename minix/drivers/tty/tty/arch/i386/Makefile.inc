# Makefile for arch-dependent TTY code
.include <bsd.own.mk>

HERE=${.CURDIR}/arch/${MACHINE_ARCH}
.PATH:  ${HERE}

SRCS +=	console.c keyboard.c rs232.c

SRCS +=	gop_font.S
# Resolve the font relative to the source tree, even when building in objdir.
AFLAGS.gop_font.S+=	-DGOP_FONT_FILE='"${NETBSDSRCDIR}/etc/fonts/cp437.fnt"'
gop_font.o: ${NETBSDSRCDIR}/etc/fonts/cp437.fnt
