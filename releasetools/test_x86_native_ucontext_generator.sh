#!/bin/sh
# Actual i386 offset generation via the existing MINIX host script and
# NBMake rules; no target execution, context layout changes, or AMD64 stub.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 NBMAKE STAGED_HEADERS" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
headers=$(cd "$2" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
x86_archive_check_input "$headers"
bits=32
x86_archive_model
inc="$headers/ELF32"
if [ "$native_archive" = yes ]; then
    label='actual MINIX Clang'; compiler="$X86_TARGET_CLANG -target $triple"
    active_cc=clang
else
    label='host-model GCC'; compiler="$model_cc $model_flags"
    active_cc=gcc
fi
flags="-ffreestanding -nostdinc -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -I$inc -isystem $builtin"
gen="$root/usr.bin/genassym/genassym.sh"
cf="$root/minix/lib/libc/arch/i386/sys/ucontextoffsets.cf"
mkdir "$work/obj"
# Use the actual production compiler-specific flags. Clang's integrated
# assembler rejects genassym's deliberately non-assembly XYZZY markers;
# bsd.own.mk selects external assembly mode for this compile-to-text step.
printf '%s\n' '.include <bsd.own.mk>' > "$work/flags.mk"
genassym_flags()
{
    MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" \
        -C "$work/obj" -f "$work/flags.mk" NETBSDSRCDIR="$root" \
        MACHINE=i386 MACHINE_ARCH=i386 MACHINE_CPU=i386 USETOOLS=no \
        _SRC_TOP_OBJ_="$work/obj" ACTIVE_CC="$1" -V '${GENASSYM_CPPFLAGS}'
}
gcc_flags=$(genassym_flags gcc)
clang_flags=$(genassym_flags clang)
# Make sure both production settings are tested even in the host lane.
test -z "$(printf '%s' "$gcc_flags" | tr -d '[:space:]')"
test "$(printf '%s' "$clang_flags" | tr -d '[:space:]')" = -no-integrated-as
case "$active_cc" in
    clang) gen_flags=$clang_flags;;
    gcc) gen_flags=$gcc_flags;;
esac
cat > "$work/Makefile" <<'MAKE'
.include "${NETBSDSRCDIR}/minix/lib/libc/arch/${ARCHSUBDIR}/sys/Makefile.inc"
MAKE
runmake()
{
    "$nbmake" -m "$root/share/mk" -C "$work/obj" -f "$work/Makefile" \
        NETBSDSRCDIR="$root" MACHINE=i386 MACHINE_ARCH=i386 MACHINE_CPU=i386 ARCHSUBDIR=i386 \
        TOOL_GENASSYM="sh $gen" CC="$compiler" CFLAGS="$flags" CPPFLAGS= PROF= GENASSYM_CPPFLAGS="$gen_flags" \
        _MKTARGET_CREATE=true "$@"
}
for arch in i386 arm; do
    case "$arch" in i386) machine=i386; march=i386;; arm) machine=evbarm; march=earm;; esac
    "$nbmake" -m "$root/share/mk" -C "$work/obj" -f "$work/Makefile" \
        NETBSDSRCDIR="$root" MACHINE="$machine" MACHINE_ARCH="$march" MACHINE_CPU="$arch" ARCHSUBDIR="$arch" \
        -V '${SRCS}' > "$work/raw"
    awk '{for(i=1;i<=NF;i++) print $i}' "$work/raw" > "$work/actual"
    printf '%s\n' __sigreturn.S _do_kernel_call_intr.S _ipc.S brksize.S ipc_minix_kerninfo.S ucontext.S > "$work/expected"
    cmp "$work/expected" "$work/actual"
    "$nbmake" -m "$root/share/mk" -C "$work/obj" -f "$work/Makefile" \
        NETBSDSRCDIR="$root" MACHINE="$machine" MACHINE_ARCH="$march" MACHINE_CPU="$arch" ARCHSUBDIR="$arch" \
        -V '${INCS}' > "$work/inc"
    grep -Fx ucontextoffsets.h "$work/inc"
done
# Original successful command, with the source known to exist. Neither
# invocation compiles or executes an executable target program.
cat "$cf" > "$work/old-input"
# shellcheck disable=SC2086
sh "$gen" -- $compiler $flags $gen_flags < "$work/old-input" > "$work/expected-header"
test "$(grep -c '^#define' "$work/expected-header")" -eq 18
runmake ucontextoffsets.h
cmp "$work/expected-header" "$work/obj/ucontextoffsets.h"
test ! -e "$work/obj/ucontextoffsets.h.tmp"
# The generator normally succeeds on empty input. The new recipe must fail
# without replacing a previously valid header, just as on compile failure.
: > "$work/empty.cf"
printf '%s\n' 'include <missing_ucontext_generation_test_header.h>' > "$work/bad.cf"
for failure in empty bad missing tool; do
    touch -t 200001010000 "$work/obj/ucontextoffsets.h"
    case "$failure" in
      empty) set -- "CF=$work/empty.cf";;
      bad) set -- "CF=$work/bad.cf";;
      missing) set -- "CF=$work/missing.cf";;
      tool) set -- TOOL_GENASSYM=false;;
    esac
    if runmake "$@" ucontextoffsets.h > "$work/failure.log" 2>&1; then
        echo "Unexpected successful $failure offset generation" >&2; cat "$work/failure.log" >&2; exit 1
    fi
    cmp "$work/expected-header" "$work/obj/ucontextoffsets.h"
    test ! -e "$work/obj/ucontextoffsets.h.tmp"
done
runmake ucontextoffsets.h
cmp "$work/expected-header" "$work/obj/ucontextoffsets.h"
echo "PASS: $label actual i386 ucontext offset generation (18 unchanged definitions, atomic failure), i386/ARM unchanged source graphs; no target execution"
