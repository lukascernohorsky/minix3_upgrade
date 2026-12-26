#!/bin/sh
# Compile the actual existing i386 kernel process-offset generator to
# assembly text, never execute a target binary or invent AMD64 offsets.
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
if [ "$native_archive" = yes ]; then
    label='actual MINIX Clang'; compiler="$X86_TARGET_CLANG -target $triple"; active_cc=clang
else
    label='host-model GCC'; compiler="$model_cc $model_flags"; active_cc=gcc
fi
gen="$root/usr.bin/genassym/genassym.sh"
cf="$root/minix/kernel/arch/i386/procoffsets.cf"
mkdir "$work/obj"
kernelmake()
{
    MAKEOBJDIR="$work/obj" MAKESYSPATH="$root/share/mk" \
        "$nbmake" -m "$root/share/mk" -C "$root/minix/kernel" \
        MACHINE=i386 MACHINE_ARCH=i386 NETBSDSRCDIR="$root" MAKECONF=/dev/null \
        USETOOLS=no ACTIVE_CC="$active_cc" CC="$compiler" TOOL_GENASSYM="sh $gen" "$@"
}
# Query the actual production parent's settings, including the Clang
# genassym exception proven in the ucontext generator qualification.
cflags=$(kernelmake USE_BITCODE=no -V '${CFLAGS}')
cppflags=$(kernelmake USE_BITCODE=no -V '${CPPFLAGS}')
prof=$(kernelmake USE_BITCODE=no -V '${PROF}')
genflags=$(kernelmake USE_BITCODE=no -V '${GENASSYM_CPPFLAGS}')
case "$active_cc" in
    clang) test "$(printf '%s' "$genflags" | tr -d '[:space:]')" = -no-integrated-as;;
    gcc) test -z "$(printf '%s' "$genflags" | tr -d '[:space:]')";;
esac
stageflags="-ffreestanding -nostdinc -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -I$headers/ELF32 -isystem $builtin"
# Check exactly the output of the previous successful generator command.
# Shell word expansion deliberately follows the production make recipe.
cat "$cf" > "$work/old-input"
# shellcheck disable=SC2086
sh "$gen" -- $compiler $cflags $cppflags $stageflags $prof $genflags < "$work/old-input" > "$work/expected-header"
test "$(grep -c '^#define ' "$work/expected-header")" -eq 15
runmake()
{
    kernelmake USE_BITCODE=no "CPPFLAGS=$cppflags $stageflags" "$@"
}
runmake procoffsets.h
cmp "$work/expected-header" "$work/obj/procoffsets.h"
test ! -e "$work/obj/procoffsets.h.tmp"
# The same exact build must neither run the generator unnecessarily nor
# silently change the original source or generated output.
runmake procoffsets.h > "$work/repeat.log" 2>&1
grep -F 'is up to date' "$work/repeat.log"
cmp "$work/expected-header" "$work/obj/procoffsets.h"
: > "$work/empty.cf"
printf '%s\n' 'invalid_procoffsets_fixture' > "$work/malformed.cf"
for failure in empty malformed missing compiler tool; do
    touch -t 200001010000 "$work/obj/procoffsets.h"
    case "$failure" in
        empty) set -- "PROCOFFSETS_INPUT=$work/empty.cf";;
        malformed) set -- "PROCOFFSETS_INPUT=$work/malformed.cf";;
        missing) set -- "PROCOFFSETS_INPUT=$work/missing.cf";;
        compiler) set -- CC=false;;
        tool) set -- TOOL_GENASSYM=false;;
    esac
    if runmake "$@" procoffsets.h > "$work/failure.log" 2>&1; then
        echo "Unexpected successful $failure process-offset generation" >&2
        cat "$work/failure.log" >&2
        exit 1
    fi
    cmp "$work/expected-header" "$work/obj/procoffsets.h"
    test ! -e "$work/obj/procoffsets.h.tmp"
done
runmake procoffsets.h
cmp "$work/expected-header" "$work/obj/procoffsets.h"
# Bitcode-mode source rules intentionally retain the original generator
# exclusion from LTO; inspect the real make command, do not build bitcode.
touch -t 200001010000 "$work/obj/procoffsets.h"
kernelmake USE_BITCODE=yes "CPPFLAGS=$cppflags $stageflags" -n procoffsets.h > "$work/bitcode"
grep -Eq 'genassym.*-fno-lto|-fno-lto' "$work/bitcode"
runmake procoffsets.h
cmp "$work/expected-header" "$work/obj/procoffsets.h"
# Independently exercise the actual four-CPU layout. An object directory
# with a different build configuration is always regenerated here.
smp_cppflags=$(kernelmake USE_BITCODE=no CONFIG_SMP=yes CONFIG_MAX_CPUS=4 -V '${CPPFLAGS}')
smp_cflags=$(kernelmake USE_BITCODE=no CONFIG_SMP=yes CONFIG_MAX_CPUS=4 -V '${CFLAGS}')
# shellcheck disable=SC2086
sh "$gen" -- $compiler $smp_cflags $smp_cppflags $stageflags $prof $genflags < "$work/old-input" > "$work/smp-expected"
test "$(grep -c '^#define ' "$work/smp-expected")" -eq 15
if cmp -s "$work/expected-header" "$work/smp-expected"; then
    echo "SMP layout did not differ from the uniprocessor layout" >&2; exit 1
fi
touch -t 200001010000 "$work/obj/procoffsets.h"
kernelmake USE_BITCODE=no CONFIG_SMP=yes CONFIG_MAX_CPUS=4 "CPPFLAGS=$smp_cppflags $stageflags" procoffsets.h
cmp "$work/smp-expected" "$work/obj/procoffsets.h"
test ! -e "$work/obj/procoffsets.h.tmp"
echo "PASS: $label actual i386 kernel process-offset generation (15 unchanged definitions in each UP/SMP layout, atomic failure, bitcode flag retained); no target execution"
