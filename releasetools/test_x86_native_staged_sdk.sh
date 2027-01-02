#!/bin/sh
# Join actual installed public headers, complete startup objects and the
# already-qualified production component libraries into one moved SDK.
# Deliberately retain partial-library names and unresolved OS imports.
set -eu
[ "$#" -eq 8 ] || { echo "usage: $0 HEADERS CSU RUNTIME STRING STDIO NUMERIC LOCALE TIMEUTIL" >&2; exit 2; }
headers=$(cd "$1" && pwd -P); csu=$(cd "$2" && pwd -P)
runtime=$(cd "$3" && pwd -P); string=$(cd "$4" && pwd -P)
stdio=$(cd "$5" && pwd -P); numeric=$(cd "$6" && pwd -P)
locale=$(cd "$7" && pwd -P); timeutil=$(cd "$8" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
if [ "$native_archive" = yes ]; then
    label='actual MINIX Clang + MINIX binutils'
else
    label='host-model GCC'
fi
for dir in "$headers" "$csu" "$runtime" "$string" "$stdio" "$numeric" "$locale" "$timeutil"; do
    x86_archive_check_input "$dir"
done
cat > "$work/client.c" <<'CLIENT'
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <fenv.h>
_Static_assert(sizeof(void *) == EXPECTED_WIDTH, "pointer");
_Static_assert(sizeof(uintptr_t) == EXPECTED_WIDTH, "uintptr_t");
static int compare_int(const void *a, const void *b)
{
    int x = *(const int *)a, y = *(const int *)b;
    return (x > y) - (x < y);
}
int main(void)
{
    int data[] = {7, 3, 5, 1, 3};
    char dest[8] = {0};
    div_t d = div(17, 5);
    int saved = fegetround();
    qsort(data, sizeof(data)/sizeof(data[0]), sizeof(data[0]), compare_int);
    memcpy(dest, "minix", 6);
    if (fesetround(saved) != 0) return 1;
    return d.quot != 3 || d.rem != 2 || data[0] != 1 ||
        strlen(dest) != 5 || strcmp(dest, "minix") != 0 ||
        difftime((time_t)100, (time_t)40) != 60.0;
}
CLIENT
for bits in 32 64; do
    case "$bits" in
      32) machdesc='Intel 80386'; emulation=elf_i386; header_count=715; stdlib_count=13; runtime_count=28;;
      64) machdesc='Advanced Micro Devices X86-64'; emulation=elf_x86_64; header_count=676; stdlib_count=12; runtime_count=32;;
    esac
    x86_archive_model
    stage="$work/original$bits"; relocated="$work/relocated$bits"
    mkdir "$stage" "$stage/lib" "$stage/csu"
    cp -RP "$headers/ELF$bits" "$stage/include"
    : > "$work/provenance"
    for src in "$csu/ELF$bits/"*.o; do
        name=${src##*/}
        cp "$src" "$stage/csu/$name"
        printf '%s\t%s\n' "$src" "csu/$name" >> "$work/provenance"
    done
    test "$(wc -l < "$work/provenance")" -eq 8
    for name in crt0 gcrt0 crti crtn crtbegin crtend sysident crtbeginS; do
        test -f "$stage/csu/$name.o"
    done
    for spec in "$runtime/libc-stdlib.$bits.a:libc-stdlib.a:$stdlib_count" \
        "$string/libc-string.$bits.a:libc-string.a:58" \
        "$stdio/libc-stdio.$bits.a:libc-stdio.a:102" \
        "$numeric/libc-numeric.$bits.a:libc-numeric.a:62" \
        "$locale/libc-locale.$bits.a:libc-locale.a:68" \
        "$timeutil/libc-time.$bits.a:libc-time.a:6" \
        "$timeutil/libc-utility.$bits.a:libc-utility.a:18" \
        "$runtime/compiler-rt.$bits.a:libcompiler-rt-components.a:$runtime_count"; do
        tail=${spec#*:}; src=${spec%%:*}; name=${tail%%:*}; count=${tail##*:}
        "$target_ar" t "$src" > "$work/members"
        test "$(wc -l < "$work/members")" -eq "$count"
        cp "$src" "$stage/lib/$name"
        printf '%s\t%s\n' "$src" "lib/$name" >> "$work/provenance"
    done
    cp "$timeutil/fenv.$bits.o" "$stage/lib/fenv.o"
    printf '%s\t%s\n' "$timeutil/fenv.$bits.o" lib/fenv.o >> "$work/provenance"
    test "$(wc -l < "$work/provenance")" -eq 17
    mv "$stage" "$relocated"; test ! -e "$stage"

    # Verify everything we copied after physical relocation. Preserve relative
    # aliases, compare actual bytes, and reject missing/extra files and links.
    (cd "$headers/ELF$bits"; find . -type f -print | sort) > "$work/headers.files"
    (cd "$relocated/include"; find . -type f -print | sort) > "$work/actual.files"
    cmp "$work/headers.files" "$work/actual.files"
    actual_header_count=$(wc -l < "$work/actual.files")
    test "$actual_header_count" -eq "$header_count" || {
        echo "ELF$bits staged header count $actual_header_count, expected $header_count" >&2; exit 1;
    }
    while IFS= read -r file; do
        cmp "$headers/ELF$bits/$file" "$relocated/include/$file"
    done < "$work/headers.files"
    (cd "$headers/ELF$bits"; find . -type l -print | sort) > "$work/headers.links"
    (cd "$relocated/include"; find . -type l -print | sort) > "$work/actual.links"
    cmp "$work/headers.links" "$work/actual.links"
    test "$(wc -l < "$work/actual.links")" -eq 18
    while IFS= read -r file; do
        test "$(readlink "$headers/ELF$bits/$file")" = "$(readlink "$relocated/include/$file")"
    done < "$work/headers.links"
    tab=$(printf '\t')
    while IFS="$tab" read -r src path; do
        cmp "$src" "$relocated/$path"
    done < "$work/provenance"
    find "$relocated" -type f > "$work/list"
    test "$(wc -l < "$work/list")" -eq "$((header_count + 17))"
    test ! -e "$relocated/lib/libc.a"

    # The compiler can only see the relocated installed header subset
    # and its own builtin headers. No source tree or host libc fallback.
    x86_archive_compile -U_FORTIFY_SOURCE -ffreestanding -fno-builtin \
        -fno-pie -fno-pic -nostdinc -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
        "-DEXPECTED_WIDTH=$((bits/8))" "-I$relocated/include" -isystem "$builtin" \
        -Wall -Wextra -Werror -O2 -c "$work/client.c" -o "$work/client.$bits.o"
    link()
    {
        mode=$1; shift
        set -- "$@" \
            -L "$relocated/lib" --start-group -l:libc-stdlib.a -l:libc-string.a \
            -l:libc-stdio.a -l:libc-numeric.a -l:libc-locale.a -l:libc-time.a \
            -l:libc-utility.a -l:libcompiler-rt-components.a "$relocated/lib/fenv.o" \
            --end-group
        if [ "$mode" = startup ]; then
            set -- "$@" "$startup/crtend.o" "$startup/crtn.o"
        fi
        "$target_ld" -m "$emulation" -r "$@"
    }
    link pure "$work/client.$bits.o" -Map "$work/pure.map" -o "$work/pure.$bits.o"
    "${NM:-nm}" -u -P "$work/pure.$bits.o" > "$work/imports"
    test ! -s "$work/imports" || { cat "$work/imports"; exit 1; }
    for lib in libc-stdlib libc-string libc-time; do
        grep -F "$relocated/lib/$lib.a(" "$work/pure.map" >/dev/null
    done
    "${NM:-nm}" -g -P "$work/pure.$bits.o" > "$work/symbols"
    awk '$1=="_start"{bad=1} END{exit bad}' "$work/symbols"
    # Startup is genuinely consumed in production order. It must not
    # produce a runnable executable by substituting or hiding OS imports.
    startup="$relocated/csu"
    link startup "$startup/crt0.o" "$startup/crti.o" "$startup/crtbegin.o" \
        "$work/client.$bits.o" \
        -Map "$work/start.map" -o "$work/start.$bits.o"
    "${READELF:-readelf}" -h "$work/start.$bits.o" > "$work/elf"
    awk -v class="ELF$bits" -v mach="$machdesc" '
        /Class:/ {classes++; if($NF!=class) bad=1}
        /Machine:/ {machines++; sub(/^.*Machine:[[:space:]]*/, ""); if($0!=mach) bad=1}
        /Type:/ {types++; if($2!="REL") bad=1}
        END{exit bad || classes!=1 || machines!=1 || types!=1}
    ' "$work/elf"
    "${NM:-nm}" -g -P "$work/start.$bits.o" > "$work/symbols"
    for sym in main _start __start ___start _init _fini; do
        awk -v sym="$sym" '$1==sym && $2=="T"{ok=1} END{exit !ok}' "$work/symbols"
    done
    "${NM:-nm}" -u -P "$work/start.$bits.o" > "$work/imports"
    for sym in _libc_init _exit exit atexit; do
        awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/imports"
    done
    awk '$1=="main" || $1=="_init" || $1=="_fini"{bad=1} END{exit bad}' "$work/imports"
    for name in crt0 crti crtbegin crtend crtn; do
        grep -F "$startup/$name.o" "$work/start.map" >/dev/null
    done
    "${READELF:-readelf}" -n "$work/start.$bits.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    printf 'ELF%s real remaining startup imports: ' "$bits"
    awk '{printf "%s(%s) ",$1,$2} END{print ""}' "$work/imports"
    echo "PASS: $label ELF$bits relocated staged SDK, actual startup and component libraries (OS imports retained)"
done
