#!/bin/sh
# Evaluate the real build makefile configuration with native nbmake.
# No target toolchain or full release is started.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 PATH_TO_HOST_NBMAKE" >&2; exit 2; }
nbmake=$1
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$work/probe.mk" <<'MAKE'
.include <bsd.own.mk>
.include "${NETBSDSRCDIR}/external/bsd/llvm/Makefile.inc"
probe:
	@echo "${MACHINE_GNU_PLATFORM}"
	@echo "${MKWATCHDOG} ${MKACPI} ${MKAPIC} ${MKDEBUGREG} ${MKPCI} ${MKPAE} ${MKINSTALLBOOT}"
	@echo "${LLVM_PLATFORM}"
	@echo "${LLVM_CONFIGURE_ARGS:M--host=*}"
	@echo "${LLVM_CONFIGURE_ARGS:M--with-binutils-include=*}"
MAKE
check()
{
    machine=$1; arch=$2; triple=$3; defaults=$4
    MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" -f "$work/probe.mk" \
        MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
        _SRC_TOP_OBJ_="$work" USETOOLS=no HAVE_GOLD=no probe > "$work/result"
    [ "$(sed -n '1p' "$work/result")" = "$triple" ]
    [ "$(sed -n '2p' "$work/result")" = "$defaults" ]
    [ "$(sed -n '3p' "$work/result")" = "$triple" ]
    [ "$(sed -n '4p' "$work/result")" = "--host=$triple" ]
    [ "$(sed -n '5p' "$work/result")" = "--with-binutils-include=$root/external/gpl3/binutils/dist/include" ]
    MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" -f "$work/probe.mk" \
        MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
        _SRC_TOP_OBJ_="$work" USETOOLS=no HAVE_GOLD=no \
        LLVM_WITH_BINUTILS_PLUGIN_HEADER=no probe > "$work/result"
    [ "$(sed -n '4p' "$work/result")" = "--host=$triple" ]
    [ -z "$(sed -n '5p' "$work/result")" ]
    echo "PASS: actual nbmake $machine/$arch toolchain $triple and device defaults"
}
check amd64 x86_64 x86_64-elf64-minix 'no no no no no no no'
check i386 i386 i586-elf32-minix 'yes yes yes yes yes no yes'
check evbarm earm arm-elf32-minix 'no no no no no no no'
if MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" -f "$work/probe.mk" \
    MACHINE=amd64 MACHINE_ARCH=x86_64 NETBSDSRCDIR="$root" \
    _SRC_TOP_OBJ_="$work" USETOOLS=no HAVE_GOLD=2.23 \
    LLVM_WITH_BINUTILS_PLUGIN_HEADER=no probe > "$work/gold" 2>&1; then
    echo 'Unexpectedly accepted a Gold build without its plugin header' >&2
    exit 1
fi
grep -F 'LLVM_WITH_BINUTILS_PLUGIN_HEADER=no requires HAVE_GOLD=no' "$work/gold"
