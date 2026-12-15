#	$NetBSD: Makefile,v 1.6 2023/06/03 21:26:28 lukem Exp $

PROG=		bootx64.efi
OBJFMT=		pei-x86-64
NEWVERSWHAT=	"EFI Boot (x64)"

EXTRA_SOURCES=	efibootx64.c startprog64.S multiboot64.S
EXTRA_SOURCES+=	minix_mb1.c minix_efi_launch.c minix_multiboot1.S
EXTRA_SOURCES+=	minix_efi_image.c minix_efi_boot.c minix_efi_exec.c
CPPFLAGS+=	-DMINIX_EFI_NATIVE

COPTS+=		-mno-red-zone
CPPFLAGS+=	-DEFI_FUNCTION_WRAPPER

# Follow the suit of Makefile.kern.inc; needed for the lfs64 union
# accessors -- they don't actually dereference the resulting pointer,
# just use it for type-checking.
CWARNFLAGS+=	${CC_WNO_ADDRESS_OF_PACKED_MEMBER}

.include "${.CURDIR}/../Makefile.efiboot"
