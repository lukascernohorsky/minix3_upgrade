#!/bin/sh
# Build the actual production AUDIT-profile stdio archive for both x86 data models.
# External libc/OS dependencies are inventoried, not replaced with host stubs.
set -eu
[ "$#" -ge 2 ] && [ "$#" -le 3 ] || { echo "usage: $0 PATH_TO_NBMAKE QUALIFIED_STRING_ARCHIVES [NEW_STDIO_ARCHIVE_DIRECTORY]" >&2; exit 2; }
archive_dir=
if [ "$#" -eq 3 ]; then
    mkdir "$3"
    archive_dir=$(cd "$3" && pwd -P)
fi
string_dir=$(cd "$2" && pwd -P)
[ "$(uname -m)" = x86_64 ] || exit 2
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
x86_archive_mode
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_check_input "$string_dir"
expected='clrerr dprintf fclose fdopen feof ferror fflush fgetc fgetln fgetpos fgets fgetstr fgetwc fgetwln fgetws fileno findfp flags flockfile fopen fparseln fprintf fpurge fputc fputs fputwc fputws fread freopen fscanf fseek fseeko fsetpos ftell ftello funopen fvwrite fwalk fwide fwprintf fwrite fwscanf getc getchar getdelim getline gettemp getw getwc getwchar makebuf mkdtemp mkstemp mkstemps mkostemp mkostemps perror printf putc putchar puts putw putwc putwchar refill remove rewind rget scanf setbuf setbuffer setvbuf snprintf_ss sscanf stdio swprintf swscanf tmpfile ungetc ungetwc vasprintf vdprintf vfprintf vfscanf vfwprintf vfwscanf vprintf vscanf vsnprintf vsnprintf_ss vsscanf vswprintf vswscanf vwprintf vwscanf wbuf wprintf wscanf wsetup fmemopen open_memstream open_wmemstream'
for name in $expected; do printf '%s.c\n' "$name"; done | sort > "$work/expected-sources"
test "$(wc -l < "$work/expected-sources")" -eq 102
cat > "$work/client.c" <<'C'
#include <stdio.h>
#include <wchar.h>
/* Typed references to ordinary public stream and formatting interfaces.
 * This target client is linked relocatably only, never executed on the host. */
unsigned char stdio_file_layout[sizeof(FILE)];
unsigned char stdio_pointer_layout[sizeof(void *)];
int ordinary_output(FILE *stream, const char *label)
{
    char text[64];
    wchar_t wide[32];
    int n = snprintf(text,sizeof(text),"label=%s",label);
    if (n < 0 || swprintf(wide,32,L"%d",n) < 0) return -1;
    if (fputs(text,stream) < 0 || fflush(stream) != 0) return -1;
    return n;
}
C
for bits in 32 64; do
    case "$bits" in
        32) model=i386; machine=i386; elf_machine='Intel 80386'; emulation=elf_i386; width=4; file_size=88;;
        64) model=x86_64; machine=amd64; elf_machine='Advanced Micro Devices X86-64'; emulation=elf_x86_64; width=8; file_size=152;;
    esac
    x86_archive_model
    sh releasetools/prepare_x86_model_headers.sh "$bits" "$work/inc$bits"
    ln -s "$root/sys/sys/fcntl.h" "$work/inc$bits/fcntl.h"
    src="$work/src$bits"; obj="$work/obj$bits"
    mkdir "$src" "$obj"
    cat > "$src/Makefile" <<MAKE
LIB=libc-stdio-sdk
LIBCDIR=$root/lib/libc
ARCHDIR=$root/lib/libc/arch/$model
LIBC_MACHINE_ARCH=$model
LIBC_MACHINE_CPU=$model
__MINIX=yes
AUDIT=yes
.include <bsd.own.mk>
.include "$root/lib/libc/stdio/Makefile.inc"
.PATH: $root/lib/libc/stdio
.include <bsd.lib.mk>
MAKE
    stdio_make()
    {
        MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" "$nbmake" \
            -m "$root/share/mk" -C "$src" MACHINE="$machine" MACHINE_ARCH="$model" \
            NETBSDSRCDIR="$root" _SRC_TOP_OBJ_="$obj" USETOOLS=no MKUNPRIVED=yes \
            CC="$model_cc" AR="$target_ar" RANLIB="$target_ranlib" NM="${NM:-nm}" \
            MKPIC=no MKPROFILE=no MKLINT=no LORDER="sh $root/usr.bin/lorder/lorder.sh" TSORT=tsort \
            CFLAGS="$model_flags -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D_LIBC -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" \
            CPPFLAGS="-I$work/inc$bits -I$root/minix/include -I$root/include -I$root/sys -I$root/lib/libc/include -I$root/lib/libc/stdio -I$root/lib/libc/gdtoa -I$root/lib/libc/locale -isystem $builtin" "$@"
    }
    sources=$(stdio_make -V SRCS)
    printf '%s\n' $sources | sort > "$work/actual-sources"
    cmp "$work/expected-sources" "$work/actual-sources"
    if ! stdio_make liblibc-stdio-sdk.a > "$work/compile.log" 2>&1; then
        tail -80 "$work/compile.log"; exit 1
    fi
    x86_archive_check_compiles "$work/compile.log" 102
    archive="$obj/liblibc-stdio-sdk.a"
    "$target_ar" t "$archive" > "$work/members"
    sort "$work/members" > "$work/members.sorted"
    sed 's/\.c$/.o/' "$work/expected-sources" | sort > "$work/members.expected"
    cmp "$work/members.expected" "$work/members.sorted"
    while read -r member; do
        input="$root/lib/libc/stdio/${member%.o}.c"
        test "$(grep -F -c "$input -o $member" "$work/compile.log")" -eq 1
        "${READELF:-readelf}" -h "$obj/$member" > "$work/header"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/header"
        grep -Eq "Machine:[[:space:]]+$elf_machine" "$work/header"
    done < "$work/members"
    x86_archive_compile -U_FORTIFY_SOURCE -ffreestanding -fno-builtin -fno-pie -fno-pic -nostdinc \
        -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -I"$work/inc$bits" -Iminix/include -Iinclude -Isys \
        -isystem "$builtin" -Wall -Wextra -Werror -O2 -c "$work/client.c" -o "$work/client.$bits.o"
    "$target_ld" -m "$emulation" -r "$work/client.$bits.o" --whole-archive "$archive" --no-whole-archive -o "$work/linked.$bits.o"
    "${NM:-nm}" -u -P "$work/linked.$bits.o" > "$work/undefined"
    "${NM:-nm}" -g -P "$work/linked.$bits.o" > "$work/symbols"
    for name in snprintf swprintf fputs fflush printf fprintf vfprintf vsnprintf vfwprintf vswprintf fopen fclose fread fwrite fseek ftell ungetc ungetwc fmemopen open_memstream open_wmemstream; do
        awk -v sym="$name" '$1==sym && ($2=="T" || $2=="W") {ok=1} END{exit !ok}' "$work/symbols"
    done
    for name in __sread __swrite __sclose __sfvwrite __swsetup __swbuf; do
        awk -v sym="$name" '$1==sym && $2=="T" {ok=1} END{exit !ok}' "$work/symbols"
    done
    "${READELF:-readelf}" -sW "$work/linked.$bits.o" > "$work/layout"
    awk -v width="$width" -v file_size="$file_size" '$8=="stdio_file_layout" && $4=="OBJECT" && $7!="UND" {size=$3} $8=="__sF" && $4=="OBJECT" && $7!="UND" {streams=$3} $8=="stdio_pointer_layout" && $4=="OBJECT" && $7!="UND" {ptr=$3} END{exit !(size==file_size && streams==3*size && ptr==width)}' "$work/layout"
    awk '$8=="stdio_file_layout" && $4=="OBJECT" && $7!="UND" {print "FILE size:", $3}' "$work/layout"
    # Connect the previously qualified production string archive, not a
    # host substitute. The exact unresolved-set delta must consist of the
    # eight string providers used by stdio; no new imports may appear.
    string_archive="$string_dir/libc-string.$bits.a"
    test -f "$string_archive"
    "$target_ar" t "$string_archive" > "$work/string-members"
    test "$(wc -l < "$work/string-members")" -eq 58
    "$target_ld" -m "$emulation" -r "$work/client.$bits.o" --whole-archive "$archive" "$string_archive" --no-whole-archive -o "$work/combined.$bits.o"
    "${NM:-nm}" -u -P "$work/combined.$bits.o" > "$work/combined-undefined"
    awk 'NF>1 {print $1}' "$work/undefined" | sort -u > "$work/before"
    awk 'NF>1 {print $1}' "$work/combined-undefined" | sort -u > "$work/after"
    test -s "$work/before" && test -s "$work/after"
    comm -23 "$work/before" "$work/after" > "$work/resolved"
    comm -13 "$work/before" "$work/after" > "$work/new"
    test ! -s "$work/new"
    printf '%s\n' memchr memcpy memset strchr strlen wcslen wmemchr wmemset | sort > "$work/expected-resolved"
    cmp "$work/resolved" "$work/expected-resolved"
    printf 'External target imports ELF%s after linking real string archive (%s remain):\n' "$bits" "$(wc -l < "$work/after" | tr -d '[:space:]')"
    cat "$work/after"
    printf 'PASS: ELF%s stdio + production string link resolved exactly eight target imports\n' "$bits"
    if test -n "$archive_dir"; then
        cp "$archive" "$archive_dir/libc-stdio.$bits.a"
    fi
    printf 'PASS: ELF%s production stdio AUDIT archive (%s objects), exact manifest, target FILE layout and ordinary typed client\n' "$bits" "$(wc -l < "$work/members" | tr -d '[:space:]')"
    if [ "$native_archive" = yes ]; then
        echo "PASS: actual MINIX Clang + MINIX binutils ELF$bits production NBMake stdio archive"
    fi
done
x86_archive_export
