#!/bin/sh
# Build the actual LLVM/Clang target/driver host libraries and tablegen
# tools with the repository's native nbmake manifests. No target execution.
set -eu
[ "$#" -ge 2 ] && [ "$#" -le 3 ] || { echo "usage: $0 PATH_TO_HOST_NBMAKE NEW_OUTPUT_DIRECTORY [libraries|full]" >&2; exit 2; }
mode=${3:-libraries}
case "$mode" in libraries|full) ;; *) exit 2;; esac
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
# Refuse to reuse objects from different source or target configurations.
mkdir "$2"
work=$(CDPATH= cd -- "$2" && pwd)
cd "$(dirname "$0")/.."
root=$PWD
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
    LLVM_WITH_BINUTILS_PLUGIN_HEADER=no \
    HOST_CC="${HOST_CC:-cc}" HOST_CXX="${HOST_CXX:-c++}" \
    config/config.status need-dl need-terminfo > "$work/configure.log" 2>&1 ||
    { tail -80 "$work/configure.log" >&2; exit 1; }
grep -Fx '#define LLVM_DEFAULT_TARGET_TRIPLE "x86_64-elf64-minix"' \
    "$config/config/include/llvm/Config/config.h"
grep -Eq '^BINUTILS_INCDIR[[:space:]]*:=[[:space:]]*$' \
    "$config/config/Makefile.config"

hostmake()
{
    dir=$1; shift
    mkdir -p "$prefix$root/$dir"
    MAKEOBJDIRPREFIX="$prefix" MAKESYSPATH="$root/share/mk" \
        "$nbmake" -m "$root/share/mk" -C "$root/$dir" \
        MACHINE=amd64 MACHINE_ARCH=x86_64 NETBSDSRCDIR="$root" \
        _SRC_TOP_OBJ_="$prefix" TOOLDIR="$work/hosttools" USETOOLS=yes \
        HAVE_GOLD=no LLVM_WITH_BINUTILS_PLUGIN_HEADER=no \
        NOCOMPATLIB=yes HOST_CC="${HOST_CC:-cc}" \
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

# Optional native host cross-compiler qualification. Build the real
# compiler and its backend libraries only; the MINIX kernel/release gate
# is unchanged and no generated target program is executed.
if [ "$mode" = full ]; then
    for dir in "$root"/tools/llvm-lib/*/; do
        mkdir -p "$libs/$(basename "$dir")"
    done
    hostmake tools/llvm-lib MKLLD=no MKLLDB=no MKMCLINKER=no \
        TOOL_LLVM_TBLGEN="$prefix$root/tools/llvm-tblgen/nbllvm-tblgen" \
        TOOL_CLANG_TBLGEN="$prefix$root/tools/llvm-clang-tblgen/nbclang-tblgen"
    hostmake tools/llvm-clang MKLLD=no MKLLDB=no MKMCLINKER=no
    compiler="$prefix$root/tools/llvm-clang/x86_64-elf64-minix-clang"
    test -x "$compiler"
    "$compiler" --version
    cat > "$work/ordinary.c" <<'C'
/* Ordinary freestanding data-model and integer arithmetic fixture. */
#ifndef __minix__
#error missing MINIX target identity
#endif
#if __minix__ != 3 || !defined(__ELF__)
#error unexpected target identity
#endif
#if __SIZEOF_POINTER__ != EXPECTED_POINTER_BYTES
#error unexpected pointer width
#endif
unsigned ordinary(unsigned value) { return value * 7U + 3U; }
C
    for bits in 32 64; do
        case "$bits" in
            32) triple=i586-elf32-minix; bytes=4;;
            64) triple=x86_64-elf64-minix; bytes=8;;
        esac
        "$compiler" -target "$triple" -ffreestanding -nostdinc \
            -Wall -Wextra -Werror -O2 -DEXPECTED_POINTER_BYTES="$bytes" \
            -fintegrated-as -c "$work/ordinary.c" -o "$work/ordinary.$bits.o"
        "${READELF:-readelf}" -h "$work/ordinary.$bits.o" > "$work/elf.$bits"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf.$bits"
        "${NM:-nm}" -g --defined-only "$work/ordinary.$bits.o" > "$work/ordinary-symbols.$bits"
        grep -Eq '[[:space:]]T[[:space:]]+ordinary$' "$work/ordinary-symbols.$bits"
        echo "PASS: actual Clang generated $triple ELF$bits object"
    done
    # Next qualification: use that exact compiler for real checked-in
    # startup/locale/libc source and target headers. Keep the existing
    # host CC for host-only fixtures, and the relocatable-link checks.
    X86_TARGET_CLANG="$compiler" \
        X86_TARGET_BUILTIN_INC="$root/external/bsd/llvm/dist/clang/lib/Headers" \
        sh "$root/releasetools/test_x86_crt0.sh"
    # The existing partial links exercise portable C leaves. Qualify
    # the assembly providers selected by the real libc string manifest
    # separately to avoid supplying duplicate C and assembly symbols.
    X86_TARGET_CLANG="$compiler" \
        sh "$root/releasetools/test_x86_native_libc_string_manifest.sh" "$nbmake"
    # Stage actual architecture header manifests instead of source symlinks.
    X86_TARGET_CLANG="$compiler" \
        sh "$root/releasetools/test_x86_native_arch_headers.sh" "$nbmake"
    # Exercise actual bsd.lib.mk archive recipes with the just-built
    # compiler and matching MINIX binutils. The arithmetic script retains
    # its independent hand-compiled checks; run it only once per mode.
    if [ -n "${X86_BINUTILS32:-}" ] && [ -n "${X86_BINUTILS64:-}" ]; then
        production_log="$work/production-native-archives.log"
        if ! X86_NATIVE_NBMAKE_ARCHIVES=yes X86_TARGET_CLANG="$compiler" \
            X86_TARGET_BUILTIN_INC="$root/external/bsd/llvm/dist/clang/lib/Headers" \
            sh "$root/releasetools/test_x86_native_compiler_rt_manifest.sh" "$nbmake" > "$production_log" 2>&1; then
            cat "$production_log"; exit 1
        fi
        if ! X86_NATIVE_NBMAKE_ARCHIVES=yes X86_TARGET_CLANG="$compiler" \
            X86_TARGET_BUILTIN_INC="$root/external/bsd/llvm/dist/clang/lib/Headers" \
            sh "$root/releasetools/test_x86_native_string_manifest.sh" "$nbmake" >> "$production_log" 2>&1; then
            cat "$production_log"; exit 1
        fi
        cat "$production_log"
        for bits in 32 64; do
            for component in 'arithmetic and stdlib archives' 'narrow and wide string archive'; do
                marker="PASS: actual MINIX Clang + MINIX binutils ELF$bits production NBMake $component"
                test "$(grep -Fxc "$marker" "$production_log")" -eq 1
            done
        done
        echo 'PASS: actual target compiler and linker qualified through both production NBMake archive models'
    else
        X86_TARGET_CLANG="$compiler" \
            X86_TARGET_BUILTIN_INC="$root/external/bsd/llvm/dist/clang/lib/Headers" \
            sh "$root/releasetools/test_x86_native_compiler_rt_manifest.sh" "$nbmake"
    fi
    if [ -n "${X86_LLVM_COMPARE_BIN:-}" ]; then
        # Same actual target compiler; select the comparison tools only
        # within a subshell, keeping the GNU lane and default intact.
        (
            unset X86_BINUTILS32 X86_BINUTILS64
            LD="$X86_LLVM_COMPARE_BIN/ld.lld" X86_TARGET_CLANG="$compiler" \
                sh "$root/releasetools/test_x86_native_arch_headers.sh" "$nbmake"
            X86_TARGET_CLANG="$compiler" \
                X86_TARGET_BUILTIN_INC="$root/external/bsd/llvm/dist/clang/lib/Headers" \
                sh "$root/releasetools/test_x86_llvm_tools_compare.sh" \
                    "$X86_LLVM_COMPARE_BIN" "$nbmake"
        )
    fi
fi
