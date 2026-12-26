#!/bin/sh
# Exercise real kernel diagnostic header targets and dependency publication,
# without compiling or executing the kernel or IPC runtime.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 NBMAKE" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
cd "$(dirname "$0")/.."; root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
fixture="$work/src"
mkdir -p "$fixture/share" "$fixture/sys/conf" "$fixture/sys/sys" \
    "$fixture/minix/kernel/arch/i386" "$fixture/minix/kernel/system" \
    "$fixture/minix/include/minix" "$fixture/minix/lib/libc" "$work/object"
cp -R "$root/share/mk" "$fixture/share/"
cp "$root/sys/conf/osrelease.sh" "$fixture/sys/conf/"
cp "$root/sys/sys/errno.h" "$fixture/sys/sys/"
cp "$root/minix/kernel/Makefile" "$root/minix/kernel/extract-errno.sh" \
    "$root/minix/kernel/extract-mtype.sh" "$root/minix/kernel/extract-mfield.sh" "$fixture/minix/kernel/"
cp "$root/minix/kernel/arch/i386/Makefile.inc" "$fixture/minix/kernel/arch/i386/"
cp "$root/minix/kernel/Makefile.diagnostic.inc" "$root/minix/kernel/Makefile.procoffsets.inc" "$fixture/minix/kernel/"
mkdir -p "$fixture/minix/lib/libminc"
cp "$root/minix/lib/libminc/Makefile.printf.inc" "$fixture/minix/lib/libminc/"
cp "$root/minix/kernel/system/Makefile.inc" "$fixture/minix/kernel/system/"
cp "$root/minix/include/minix/com.h" "$root/minix/include/minix/callnr.h" "$fixture/minix/include/minix/"
cp -R "$root/minix/lib/libc/sys" "$fixture/minix/lib/libc/"
cp -R "$root/minix/lib/libsys" "$fixture/minix/lib/"
kernelmake()
{
    MAKEOBJDIR="$work/object" MAKESYSPATH="$fixture/share/mk" "$nbmake" \
        -m "$fixture/share/mk" -C "$fixture/minix/kernel" \
        MACHINE=i386 MACHINE_ARCH=i386 NETBSDSRCDIR="$fixture" USETOOLS=no \
        MAKECONF=/dev/null HOST_SH=sh "$@"
}
for kind in errno mtype mfield; do
    (cd "$root/minix/kernel"; sh "./extract-$kind.sh") > "$work/expected-$kind"
    test -s "$work/expected-$kind"
    kernelmake "extracted-$kind.h"
    cmp "$work/expected-$kind" "$work/object/extracted-$kind.h"
    test ! -e "$fixture/minix/kernel/extracted-$kind.h"
    kernelmake "extracted-$kind.h" > "$work/repeat-$kind" 2>&1
    grep -F 'is up to date' "$work/repeat-$kind"
    cmp "$work/expected-$kind" "$work/object/extracted-$kind.h"
done
query_list()
{
    kernelmake -V '${EXTRACT_MFIELD_INPUTS}' > "$work/raw"
    awk '{for(i=1;i<=NF;i++)print $i}' "$work/raw" | sort > "$work/actual"
    find "$fixture/minix/lib/libc/sys" "$fixture/minix/lib/libsys" \
        \( -type d -o \( -type f -name '*.c' \) \) -print > "$work/raw"
    sort "$work/raw" > "$work/expected"
    cmp "$work/expected" "$work/actual"
}
query_list
# Use separate fake source copies only. These symbols are inert fixture
# text, never built as C or used by the real kernel.
sleep 1
printf '\n#define MINIX_GENERATOR_TEST_ERRNO (_SIGN 777)\n' >> "$fixture/sys/sys/errno.h"
printf '\n#define MINIX_GENERATOR_TEST_CALL (PM_BASE + 987)\n' >> "$fixture/minix/include/minix/callnr.h"
mkdir -p "$fixture/minix/lib/libsys/arch/i386/generator-fixture"
cat > "$fixture/minix/lib/libsys/arch/i386/generator-fixture/generated-input.c" <<'C'
/* Inert text-only fixture for the diagnostic source extractor. */
message m;
m.generator_fixture = 1;
_kernel_call(MINIX_GENERATOR_TEST_CALL, &m);
C
query_list
for kind in errno mtype mfield; do
    kernelmake "extracted-$kind.h"
done
grep -Fx 'IDENT(MINIX_GENERATOR_TEST_ERRNO)' "$work/object/extracted-errno.h"
grep -Fx 'IDENT(MINIX_GENERATOR_TEST_CALL)' "$work/object/extracted-mtype.h"
grep -Fx 'IDENT(MINIX_GENERATOR_TEST_CALL, generator_fixture)' "$work/object/extracted-mfield.h"
sleep 1
rm -f "$fixture/minix/lib/libsys/arch/i386/generator-fixture/generated-input.c"
kernelmake extracted-mfield.h
cmp "$work/expected-mfield" "$work/object/extracted-mfield.h"
# A failing producer may write partial text; the previous valid header
# must remain unchanged, and the private temporary must be removed.
cp "$work/object/extracted-mtype.h" "$work/previous"
sleep 1
printf '%s\n' 'printf "partial\\n"; exit 7' > "$fixture/minix/kernel/extract-mtype.sh"
if kernelmake extracted-mtype.h > "$work/failure-log" 2>&1; then
    echo "Failing generator was accepted" >&2
    exit 1
fi
cmp "$work/previous" "$work/object/extracted-mtype.h"
test ! -e "$work/object/extracted-mtype.h.tmp"
rm -f "$fixture/minix/include/minix/callnr.h"
if (cd "$fixture/minix/kernel"; sh "$root/minix/kernel/extract-mtype.sh") > "$work/missing" 2>&1; then
    echo "Missing diagnostic input accepted" >&2
    exit 1
fi
echo 'PASS: actual i386 kernel diagnostic headers, recursive source dependencies, checked regeneration and atomic failure'
