#!/bin/sh
# Compile actual bsd.prog.mk userland objects and link only the qualified
# production components. This is a relocatable link, not an executable.
set -eu
[ "$#" -eq 7 ] || [ "$#" -eq 8 ] || {
    echo "usage: $0 NBMAKE RUNTIME STRING STDIO NUMERIC LOCALE TIMEUTIL [--host-check]" >&2
    exit 2
}
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
runtime=$(cd "$2" && pwd -P); string=$(cd "$3" && pwd -P)
stdio=$(cd "$4" && pwd -P); numeric=$(cd "$5" && pwd -P)
locale=$(cd "$6" && pwd -P); timeutil=$(cd "$7" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
if [ "$#" -eq 8 ]; then
    [ "$8" = --host-check ] && [ "$native_archive" = no ] || exit 2
    label='host-model GCC'
else
    [ "$native_archive" = yes ] || exit 2
    label='actual MINIX Clang + MINIX binutils'
fi
for archive in "$runtime" "$string" "$stdio" "$numeric" "$locale" "$timeutil"; do
    x86_archive_check_input "$archive"
done
inventory()
{
    "${NM:-nm}" -u -P "$1" > "$work/raw"
    awk '{print $1, $2}' "$work/raw" | sort > "$work/actual"
}
expected()
{
    : > "$work/expected.raw"
    for sym in $1; do printf '%s U\n' "$sym"; done >> "$work/expected.raw"
    if [ "$#" -eq 2 ]; then printf '%s w\n' "$2" >> "$work/expected.raw"; fi
    sort "$work/expected.raw" > "$work/expected"
    cmp "$work/actual" "$work/expected" || { cat "$work/actual" >&2; exit 1; }
}
elf_model()
{
    "${READELF:-readelf}" -h "$1" > "$work/elf"
    awk -v class="ELF$bits" -v mach="$machdesc" '
        /Class:/ {classes++; if ($NF!=class) bad=1}
        /Machine:/ {machines++; sub(/^.*Machine:[[:space:]]*/, ""); if ($0!=mach) bad=1}
        /Type:/ {types++; if ($2!="REL") bad=1}
        END {exit bad || classes!=1 || machines!=1 || types!=1}
    ' "$work/elf"
}
for bits in 32 64; do
    case "$bits" in
      32) machine=i386; arch=i386; machdesc='Intel 80386'; emulation=elf_i386;;
      64) machine=amd64; arch=x86_64; machdesc='Advanced Micro Devices X86-64'; emulation=elf_x86_64;;
    esac
    x86_archive_model
    # Ordinary userland programs use hosted C, unlike bare archive
    # fixtures. Keep compiler diagnostics and verify the actual mode.
    x86_archive_compile -fno-builtin -dM -E -x c /dev/null > "$work/hosted-macros"
    grep -Fx "#define __STDC_HOSTED__ 1" "$work/hosted-macros"
    if [ "$native_archive" = yes ]; then active_cc=clang; else active_cc=gcc; fi
    sh releasetools/prepare_x86_model_headers.sh "$bits" "$work/inc$bits"
    core='__cleanup __errno __fstat50 __sysconf _isatty _lseek _read abort close environ free getenv malloc realloc write'
    locale_extra='_mmap _munmap exit issetugid mmap munmap open sysconf'
    for dir in bin/echo usr.bin/basename usr.bin/dirname usr.bin/yes; do
        prog=${dir##*/}
        case "$prog" in
          echo) direct='__sF __setlocale50 __swbuf exit fflush printf setprogname strcmp'
            providers='__sF __setlocale50 __swbuf fflush printf setprogname strcmp'; leftover="$core $locale_extra";;
          basename) direct='__sF __setlocale50 basename err exit fprintf getopt optind printf strcmp strlen'
            providers='__sF __setlocale50 basename fprintf getopt optind printf strcmp strlen'; leftover="$core $locale_extra __progname err";;
          dirname) direct='__sF __setlocale50 dirname err exit fprintf getopt optind printf'
            providers='__sF __setlocale50 dirname fprintf getopt optind printf'; leftover="$core $locale_extra __progname err";;
          yes) direct='puts'; providers='puts'; leftover="$core";;
        esac
        obj="$work/$prog-$bits"; mkdir "$obj"
        progmake()
        {
            MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" \
                CPPFLAGS="-I$work/inc$bits -I$root/minix/include -I$root/include -I$root/sys -isystem $builtin" \
                CFLAGS="$model_flags -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Werror -O2" \
                "$nbmake" -m "$root/share/mk" -C "$root/$dir" \
                MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
                _SRC_TOP_OBJ_="$obj" USETOOLS=no MKUNPRIVED=yes CC="$model_cc" \
                ACTIVE_CC="$active_cc" MKPIE=no MKDEBUG=no "$@"
        }
        test "$(progmake -V PROG)" = "$prog"
        test "$(progmake -V '${SRCS}')" = "$prog.c"
        test "$(progmake -V '${OBJS}')" = "$prog.o"
        test "$(progmake -V USE_SSP)" = no
        # Do not silently reintroduce a freestanding override in NBMake.
        case " $(progmake -V '${CFLAGS}') " in *" -ffreestanding "*) exit 1;; esac
        if ! progmake "$prog.o" > "$work/compile.log" 2>&1; then cat "$work/compile.log"; exit 1; fi
        x86_archive_check_compiles "$work/compile.log" 1
        elf_model "$obj/$prog.o"
        inventory "$obj/$prog.o"; expected "$direct"
        "$target_ld" -m "$emulation" -r "$obj/$prog.o" --start-group \
            "$runtime/libc-stdlib.$bits.a" "$string/libc-string.$bits.a" \
            "$stdio/libc-stdio.$bits.a" "$numeric/libc-numeric.$bits.a" \
            "$locale/libc-locale.$bits.a" "$timeutil/libc-time.$bits.a" \
            "$timeutil/libc-utility.$bits.a" "$runtime/compiler-rt.$bits.a" \
            --end-group -Map "$work/link.map" -o "$obj/linked.o"
        elf_model "$obj/linked.o"
        grep -F "$stdio/libc-stdio.$bits.a(" "$work/link.map" >/dev/null
        "${NM:-nm}" -g -P "$obj/linked.o" > "$work/symbols"
        for sym in main $providers; do
            awk -v sym="$sym" '$1==sym && $2~/^[TWDBV]$/{ok=1} END{exit !ok}' "$work/symbols"
        done
        # The optional fegetround reference remains weak; it is not a
        # missing mandatory OS service or an excuse to suppress imports.
        inventory "$obj/linked.o"; expected "$leftover" fegetround
        "$target_ld" -m "$emulation" -r "$obj/$prog.o" -o "$obj/without.o"
        inventory "$obj/without.o"; expected "$direct"
        echo "PASS: $label ELF$bits production $prog object and component link (exact remaining imports and omitted-component control)"
    done
done
if [ "$native_archive" = no ]; then
    # Native host libc adapter for ordinary basename behavior only; this
    # executable is not a MINIX-target build and cannot satisfy native CI.
    "${CC:-cc}" -std=c99 -D_DEFAULT_SOURCE '-D__COPYRIGHT(x)=' '-D__RCSID(x)=' \
        '-D__dead=__attribute__((noreturn))' -Wall -Wextra -Werror \
        -o "$work/basename-host" "$root/usr.bin/basename/basename.c"
    check_basename()
    {
        want=$1; shift
        printf '%s\n' "$want" > "$work/expected.out"
        "$work/basename-host" "$@" > "$work/actual.out"
        cmp "$work/expected.out" "$work/actual.out"
    }
    check_basename file /a/file.txt .txt
    check_basename file.txt /a/file.txt
    check_basename file.txt /a/file.txt file.txt
    check_basename file.txt /a/file.txt .zip
    check_basename file.txt /a/file.txt ''
    check_basename '' ''
    check_basename file /a/file/
    echo 'PASS: host-ABI ordinary basename suffix and argument checks (7 cases; host libc)'
fi
