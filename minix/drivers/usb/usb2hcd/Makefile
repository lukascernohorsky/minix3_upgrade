# Native x86 USB 2.0 controller attachment service (opt-in).
PROG=	usb2hcd
SRCS=	main.c usb2.c root_port.c ehci_control.c device_descriptor.c \
	configuration_descriptor.c hid_boot.c mass_storage.c hub_metadata.c \
	string_descriptor.c cdc_line_coding.c cdc_serial_state.c cdc_network_state.c

FILES=	${PROG}.conf
FILESNAME= ${PROG}
FILESDIR= /etc/system.conf.d

DPADD+=	${LIBSYS}
LDADD+=	-lsys

.include <minix.service.mk>
