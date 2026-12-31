.include <bsd.own.mk>

.if ${MKIMAGEONLY} == "no"
SUBDIR+=	pty
.if ${MACHINE_ARCH} == "i386"
SUBDIR+=	virtio_console
.endif
.endif # ${MACHINE_ARCH} == "i386"

SUBDIR+=	tty

.include <bsd.subdir.mk>
