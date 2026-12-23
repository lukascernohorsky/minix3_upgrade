#!/bin/sh
# Build the existing portable diagnostic objects using in-tree nbmake.
# This is not a native MINIX kernel/release build.
set -eu
LC_ALL=C
export LC_ALL
[ "$#" -eq 2 ] && [ -d "$2" ] || {
    echo "usage: $0 32|64|both existing-output-directory" >&2
    exit 2
}
case "$1" in
    32|64) models=$1 ;;
    both) models='32 64' ;;
    *) echo "invalid diagnostic target" >&2; exit 2 ;;
esac
out=$(cd "$2" && pwd -P)
root=$(cd "$(dirname "$0")/../../../../.." && pwd -P)
arch="$root/minix/kernel/arch/x86_64"
# Outputs must be outside the source checkout and must not overwrite
# an existing object directory.
case "$out" in
    "$root"|"$root/"*) echo "choose an output directory outside the source tree" >&2; exit 2 ;;
esac
for bits in $models; do
    case "$bits" in
        32) name=obj.i386 ;;
        64) name=obj.amd64 ;;
    esac
    [ ! -e "$out/$name" ] && [ ! -L "$out/$name" ] || {
        echo "$out/$name already exists; choose a fresh object directory" >&2
        exit 2
    }
done
work=$(mktemp -d "$out/.diagnostics-nbmake.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
# Reuse the repository's existing make bootstrap, without invoking or
# bypassing the full target qualification in build.sh.
(
    cd "$work"
    env CC="${HOST_CC:-cc}" CFLAGS="-O" sh "$root/tools/make/configure" > configure.log 2>&1 ||
        { cat configure.log; exit 1; }
    env _TOOL_PREFIX=nb HOST_CC="${HOST_CC:-cc}" sh buildmake.sh > build.log 2>&1 ||
        { cat build.log; exit 1; }
)
test -x "$work/nbmake"
for bits in $models; do
    case "$bits" in
        32) name=obj.i386; machine="Intel 80386" ;;
        64) name=obj.amd64; machine="Advanced Micro Devices X86-64" ;;
    esac
    mkdir "$out/$name"
    (
        cd "$out/$name"
        unset MAKEFLAGS MAKEOBJDIR MAKEOBJDIRPREFIX
        "$work/nbmake" -r -f "$arch/experimental/Makefile.diagnostics" \
            ARCHDIR="$arch" BITS="$bits" CC="${CC:-cc}" all
        # The exact object targets must already be up to date (no rebuild).
        # The historical in-tree nbmake returns 1 on -q even for these
        # up-to-date targets. An ordinary second make with an intentionally
        # failing compiler proves there is no compile invocation.
        "$work/nbmake" -r -f "$arch/experimental/Makefile.diagnostics" \
            ARCHDIR="$arch" BITS="$bits" CC=false \
            "bootstrap_memory_type.$bits.o" "bootstrap_memory_accounting.$bits.o"
        for object in "bootstrap_memory_type.$bits.o" "bootstrap_memory_accounting.$bits.o"; do
            "${READELF:-readelf}" -h "$object" > "$work/header.txt"
            grep -Eq "Class:[[:space:]]+ELF$bits" "$work/header.txt"
            grep -Eq "Machine:[[:space:]]+$machine" "$work/header.txt"
            grep -Eq "Type:[[:space:]]+REL" "$work/header.txt"
            echo "PASS: native diagnostic $name/$object"
        done
    )
done
