#!/bin/sh
# Explicit host LLVM tools comparison, not a native MINIX release build.
# The GNU target toolchain lane remains the qualified reference. No fetch,
# installation or execution of a target ELF file is performed here.
set -eu
[ "$#" -eq 2 ] || {
    echo "usage: $0 VERIFIED_LLVM_BIN_DIRECTORY PATH_TO_NBMAKE" >&2
    exit 2
}
tools=$(CDPATH= cd -- "$1" && pwd -P)
nbmake=$(command -v "$2")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
if [ -n "${X86_BINUTILS32:-}" ] || [ -n "${X86_BINUTILS64:-}" ]; then
    echo "LLVM comparison must not select the GNU MINIX linker directories" >&2
    exit 2
fi
export LC_ALL=C
for name in ld.lld llvm-ar llvm-ranlib llvm-readobj llvm-nm llvm-objcopy llvm-strip llvm-objdump; do
    test -x "$tools/$name"
    "$tools/$name" --version
done
# Generic LLD x86 emulations consume the actual MINIX target objects. This
# is intentionally a relocatable-link/ABI comparison, not a replacement
# for patched GNU MINIX emulations or their installed boot linker scripts.
export LD="$tools/ld.lld" AR="$tools/llvm-ar" RANLIB="$tools/llvm-ranlib"
export X86_LLVM_INSPECT_BIN="$tools"
cd "$(dirname "$0")/.."
sh releasetools/test_x86_crt0.sh
sh releasetools/test_x86_native_libc_string_manifest.sh "$nbmake"
sh releasetools/test_x86_native_compiler_rt_manifest.sh "$nbmake"
echo 'PASS: explicit LLVM linker and archive comparison for native x86 source stages'
