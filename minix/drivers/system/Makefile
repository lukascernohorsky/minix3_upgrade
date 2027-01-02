.include <bsd.own.mk>

.if ${MACHINE_ARCH} == "earm"
SUBDIR+=	gpio
.endif # ${MACHINE_ARCH} == "earm"

SUBDIR+=	log
SUBDIR+=	random
.if ${MACHINE_ARCH} == "i386"
SUBDIR+=	virtio_rng
.endif

.include <bsd.subdir.mk>
