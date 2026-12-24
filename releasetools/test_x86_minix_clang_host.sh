#!/bin/sh
# Build the actual LLVM/Clang target/driver host libraries and tablegen
# tools with the repository's native nbmake manifests. No target execution.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 PATH_TO_HOST_NBMAKE NEW_OUTPUT_DIRECTORY" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
# Refuse to reuse objects from different source or target configurations.
mkdir "$2"
work=$(CDPATH= cd -- "$2" && pwd)
cd "$(dirname "$0")/.."
root=$PWD
[ -f external/gpl3/binutils/dist/include/plugin-api.h ] || {
    echo 'Prepare the verified Binutils source tree first.' >&2
    exit 2
}
export LC_ALL=C
jobs=${JOBS:-4}
prefix="$work/obj"
config="$work/configure"
gen="$prefix$root/tools/llvm-include"
libs="$prefix$root/tools/llvm-lib"
mkdir -p "$work/hosttools/bin" "$config" "$gen"

# Use the actual host-tool configure recipe. No installed system Clang or
# target build is substituted, and no Python build wrapper is introduced.
MAKEOBJDIR="$config" MAKESYSPATH="$root/share/mk" \
    "$nbmake" -m "$root/share/mk" -C "$root/tools/llvm" \
    MACHINE=amd64 MACHINE_ARCH=x86_64 NETBSDSRCDIR="$root" \
    _SRC_TOP_OBJ_="$prefix" USETOOLS=no HAVE_GOLD=no \
    HOST_CC="${HOST_CC:-cc}" HOST_CXX="${HOST_CXX:-c++}" \
    config/config.status need-dl need-terminfo > "$work/configure.log" 2>&1 ||
    { tail -80 "$work/configure.log" >&2; exit 1; }
grep -Fx '#define LLVM_DEFAULT_TARGET_TRIPLE "x86_64-elf64-minix"' \
    "$config/config/include/llvm/Config/config.h"

hostmake()
{
    dir=$1; shift
    mkdir -p "$prefix$root/$dir"
    MAKEOBJDIRPREFIX="$prefix" MAKESYSPATH="$root/share/mk" \
        "$nbmake" -m "$root/share/mk" -C "$root/$dir" \
        MACHINE=amd64 MACHINE_ARCH=x86_64 NETBSDSRCDIR="$root" \
        _SRC_TOP_OBJ_="$prefix" TOOLDIR="$work/hosttools" USETOOLS=yes \
        HAVE_GOLD=no NOCOMPATLIB=yes HOST_CC="${HOST_CC:-cc}" \
        HOST_CXX="${HOST_CXX:-c++}" LLVM_TOOLCONF_OBJDIR="$config" \
        LLVM_INCLUDE_OBJDIR="$gen" -j"$jobs" "$@" all \
        > "$work/${dir##*/}.log" 2>&1 || {
        tail -80 "$work/${dir##*/}.log" >&2; exit 1;
    }
    echo "PASS: native nbmake $dir"
}
for lib in LLVMSupport LLVMTableGen; do
    hostmake "tools/llvm-lib/lib$lib"
done
hostmake tools/llvm-tblgen
hostmake tools/llvm-clang-tblgen
hostmake tools/llvm-include MKLLD=no \
    TOOL_LLVM_TBLGEN="$prefix$root/tools/llvm-tblgen/nbllvm-tblgen" \
    TOOL_CLANG_TBLGEN="$prefix$root/tools/llvm-clang-tblgen/nbclang-tblgen"
for lib in LLVMOption LLVMMC clangBasic clangDriver; do
    hostmake "tools/llvm-lib/lib$lib"
done
# Link the actual Clang target and driver archives, with the same system
# library probes as the repository's host link manifest. Library order is
# intentional: the driver refers to Basic, MC, Option and Support.
linkflags=$(for file in "$config/need-dl" "$config/need-terminfo"; do
    if [ -f "$file" ]; then cat "$file"; fi
done)
# shellcheck disable=SC2046
"${HOST_CXX:-c++}" -std=c++11 -O2 -fno-rtti -fno-exceptions \
    -I"$root/external/bsd/llvm/dist/clang/include" \
    -I"$root/external/bsd/llvm/dist/llvm/include" -I"$gen" \
    -I"$config/config/include" -I"$config/config/tools/clang/include" \
    "$root/releasetools/test_x86_minix_clang_target.cpp" \
    "$libs/libclangDriver/libclangDriver.a" \
    "$libs/libclangBasic/libclangBasic.a" \
    "$libs/libLLVMMC/libLLVMMC.a" "$libs/libLLVMOption/libLLVMOption.a" \
    "$libs/libLLVMSupport/libLLVMSupport.a" \
    -lz -pthread $linkflags \
    -o "$work/clang-target-test" > "$work/link.log" 2>&1 ||
    { cat "$work/link.log" >&2; exit 1; }
"$work/clang-target-test"
