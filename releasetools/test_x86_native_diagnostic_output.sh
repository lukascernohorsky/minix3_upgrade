#!/bin/sh
# Real shared source/option rules and the production libminc output objects.
# ARM and i386 kernel checks only inspect NBMake's graph and dry-run commands.
set -eu
[ "$#" -eq 2 ] || [ "$#" -eq 3 ] || {
    echo "usage: $0 NBMAKE STAGED_HEADERS [--host-check]" >&2; exit 2
}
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
if [ "$#" -eq 3 ]; then
    [ "$3" = --host-check ] && [ "$native_archive" = no ] || exit 2
    label='host-model GCC'
else
    [ "$native_archive" = yes ] || exit 2
    label='actual MINIX Clang + MINIX binutils'
fi
x86_archive_check_input "$headers"
printf_flags='-Dputchar=kputc -DLIBSA_PRINTF_LONGLONG_SUPPORT -DLIBSA_PRINTF_WIDTH_SUPPORT'
sha256_file()
{
    if command -v sha256sum >/dev/null 2>&1; then
        value=$(sha256sum "$1") || return 1; printf '%s\n' "${value%% *}"
    elif command -v sha256 >/dev/null 2>&1; then sha256 -q "$1"
    else return 1
    fi
}
for arch in i386 earm; do
    case "$arch" in
      i386) machine=i386; graph=b09c953624bfb4c319c026b15e0a1d93e70bb687649d2867ac3b08c6f7e71d5a;;
      earm) machine=evbarm; graph=315bbf3941caea25c265e8f3a30da45dc716fda2f16c393f6c5f43e81d8cd20e;;
    esac
    obj="$work/kernel-$arch"; mkdir "$obj"
    kernelmake()
    {
        MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" \
            "$nbmake" -m "$root/share/mk" -C "$root/minix/kernel" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            MAKECONF=/dev/null USETOOLS=no "$@"
    }
    # This snapshot was taken before moving the unchanged source rules.
    for mode in no yes; do
        for var in MINLIB_OBJS_UNPAGED SYS_OBJS_UNPAGED MINC_OBJS_UNPAGED \
            UNPAGED_OBJS ORIG_UNPAGED_OBJS OBJS.kernel SRCS CPPFLAGS.subr_prf.c; do
            kernelmake USE_BITCODE="$mode" -V "\${$var}"
        done > "$work/raw"
        awk '{$1=$1;print}' "$work/raw" > "$work/graph"
        test "$(sha256_file "$work/graph")" = "$graph"
    done
    kernelmake USE_BITCODE=no -n assert.o stacktrace.o atoi.o printf.o subr_prf.o > "$work/commands"
    for input in minix/lib/libsys/assert.c minix/lib/libsys/stacktrace.c \
        minix/lib/libminc/atoi.c sys/lib/libsa/printf.c sys/lib/libsa/subr_prf.c; do
        awk -v input="$root/$input" 'index($0," -c ") && $NF==input {n++} END{exit n!=1}' "$work/commands"
    done
    awk -v input="$root/sys/lib/libsa/subr_prf.c" -v flags="$printf_flags" \
        '$NF==input && index($0," -c ") && index($0,flags) {ok=1} END{exit !ok}' "$work/commands"
    echo "PASS: $arch actual kernel diagnostic source commands and unchanged ordered object graphs (native and bitcode metadata only)"
done
expect_symbol()
{
    "${NM:-nm}" -g -P "$1" > "$work/symbols"
    awk -v sym="$2" -v kind="$3" '$1==sym && $2==kind{ok=1} END{exit !ok}' "$work/symbols"
}
for bits in 32 64; do
    case "$bits" in
      32) machine=i386; arch=i386; machdesc='Intel 80386';;
      64) machine=amd64; arch=x86_64; machdesc='Advanced Micro Devices X86-64';;
    esac
    x86_archive_model
    inc="$headers/ELF$bits"
    if [ "$native_archive" = yes ]; then active_cc=clang; else active_cc=gcc; model_cc="$model_cc $model_flags"; fi
    obj="$work/libminc-$bits"; mkdir "$obj"
    libminc_make()
    {
        MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-nostdinc -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -I$inc -isystem $builtin" \
            CFLAGS="-ffreestanding -fno-builtin -fno-stack-protector -fno-pie -fno-pic -std=gnu99 -Wall -Werror -O2" \
            "$nbmake" -m "$root/share/mk" -C "$root/minix/lib/libminc" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" MAKECONF=/dev/null USETOOLS=no MKUNPRIVED=yes CC="$model_cc" \
            ACTIVE_CC="$active_cc" USE_BITCODE=no MKPIC=no MKPROFILE=no MKDEBUG=no "$@"
    }
    test "$(libminc_make -V '${CPPFLAGS.subr_prf.c}')" = "$printf_flags"
    if ! libminc_make atoi.o printf.o subr_prf.o > "$work/compile.log" 2>&1; then
        cat "$work/compile.log"; exit 1
    fi
    x86_archive_check_compiles "$work/compile.log" 3
    for name in atoi printf subr_prf; do
        "${READELF:-readelf}" -h "$obj/$name.o" > "$work/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
        grep -Eq "Machine:[[:space:]]+$machdesc" "$work/elf"
        grep -Eq "Type:[[:space:]]+REL" "$work/elf"
    done
    expect_symbol "$obj/atoi.o" atoi T
    expect_symbol "$obj/printf.o" printf T
    expect_symbol "$obj/printf.o" vprintf U
    expect_symbol "$obj/subr_prf.o" vprintf T
    expect_symbol "$obj/subr_prf.o" kputc U
    awk '$1=="putchar"{bad=1} END{exit bad}' "$work/symbols"
    echo "PASS: $label ELF$bits three real production libminc diagnostic output objects (console provider retained; no execution)"
done
