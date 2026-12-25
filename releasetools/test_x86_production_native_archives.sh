#!/bin/sh
# Actual target compiler qualification of production source archive recipes.
# All dependency inputs are built in one fresh workspace with the same
# compiler and matching MINIX binutils. No target execution or host fallback.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 NBMAKE" >&2; exit 2; }
[ "${X86_NATIVE_NBMAKE_ARCHIVES:-no}" = yes ] || { echo "Explicit native mode required" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
cd "$(dirname "$0")/.."
. ./releasetools/x86-native-archive-tools.sh
x86_archive_mode
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
log="$work/native-archive.log"
sh releasetools/test_x86_native_archive_metadata.sh
run()
{
    if ! sh "$@" >> "$log" 2>&1; then
        cat "$log"; exit 1
    fi
}
run releasetools/test_x86_native_compiler_rt_manifest.sh "$nbmake" "$work/runtime"
run releasetools/test_x86_native_string_manifest.sh "$nbmake" "$work/string"
run releasetools/test_x86_native_stdio_manifest.sh "$nbmake" "$work/string" "$work/stdio"
run releasetools/test_x86_native_numeric_manifest.sh "$nbmake" "$work/string" "$work/stdio" "$work/runtime" "$work/numeric"
run releasetools/test_x86_native_locale_manifest.sh "$nbmake" "$work/string" "$work/stdio" "$work/runtime" "$work/numeric" "$work/locale"
cat "$log"
for bits in 32 64; do
    for component in 'arithmetic and stdlib archives' 'narrow and wide string archive' \
        'stdio archive' 'numeric archive' 'locale archive'; do
        marker="PASS: actual MINIX Clang + MINIX binutils ELF$bits production NBMake $component"
        test "$(grep -Fxc "$marker" "$log")" -eq 1
    done
    for marker in \
        "PASS: ELF$bits stdio + production string link resolved exactly eight target imports" \
        "PASS: ELF$bits numeric + stdio + string + compiler-rt target link resolved sixteen original imports and closed arithmetic dependencies" \
        "PASS: ELF$bits locale + numeric + stdio + string + compiler-rt resolved 26 original imports and closed Citrus dependencies"; do
        test "$(grep -Fxc "$marker" "$log")" -eq 1
    done
done
# Every archive has an exact checked manifest and target ELF model.
echo 'PASS: actual target compiler and linker qualified through both production NBMake archive models'
echo 'PASS: all sixteen native production component and dependency-link qualification markers (665 objects)'
