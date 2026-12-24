#!/bin/sh
# Test the real, checked-in NetBSD LLVM host-tool configure target with
# the optional Gold plugin disabled. No Binutils sources are needed.
# This tests configuration only, not a complete Clang or MINIX release.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 PATH_TO_HOST_NBMAKE" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
check()
{
    machine=$1; arch=$2; triple=$3
    obj="$work/$machine"
    mkdir "$obj"
    if ! MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" \
        "$nbmake" -m "$root/share/mk" -C "$root/tools/llvm" \
        MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
        _SRC_TOP_OBJ_="$work" USETOOLS=no HAVE_GOLD=no \
        LLVM_WITH_BINUTILS_PLUGIN_HEADER=no \
        HOST_CC="${HOST_CC:-cc}" HOST_CXX="${HOST_CXX:-c++}" \
        config/config.status > "$obj/configure.log" 2>&1; then
        cat "$obj/configure.log" >&2
        exit 1
    fi
    header="$obj/config/include/llvm/Config/config.h"
    grep -Fx "#define LLVM_DEFAULT_TARGET_TRIPLE \"$triple\"" "$header"
    grep -Fx "#define LLVM_HOST_TRIPLE \"$triple\"" "$header"
    grep -Eq '^BINUTILS_INCDIR[[:space:]]*:=[[:space:]]*$' \
        "$obj/config/Makefile.config"
    test -f "$obj/config/tools/clang/include/clang/Config/config.h"
    echo "PASS: real native LLVM/Clang configure for $machine/$arch"
}
check amd64 x86_64 x86_64-elf64-minix
check i386 i386 i586-elf32-minix
check evbarm earm arm-elf32-minix
