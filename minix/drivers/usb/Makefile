.include <bsd.own.mk>

.if ${MACHINE_ARCH} == "earm"
SUBDIR+=	usbd
.endif # ${MACHINE_ARCH} == "earm"

.if ${MACHINE_ARCH} == "i386"
SUBDIR+=	usb2hcd
.endif # ${MACHINE_ARCH} == "i386"

SUBDIR+=	usb_storage usb_hub

.include <bsd.subdir.mk>
