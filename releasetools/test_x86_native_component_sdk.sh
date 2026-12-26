#!/bin/sh
# Assemble and relocate a qualification-only SDK from real, previously
# checked component archives. This is intentionally not an installed libc,
# a target sysroot, or a runnable MINIX runtime.
set -eu
[ "$#" -eq 6 ] || { echo "usage: $0 RUNTIME STRING STDIO NUMERIC LOCALE TIME_UTIL" >&2; exit 2; }
[ "$(uname -m)" = x86_64 ] || exit 2
runtime=$(cd "$1" && pwd -P)
string=$(cd "$2" && pwd -P)
stdio=$(cd "$3" && pwd -P)
numeric=$(cd "$4" && pwd -P)
locale=$(cd "$5" && pwd -P)
timeutil=$(cd "$6" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
x86_archive_mode
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
for input in "$runtime" "$string" "$stdio" "$numeric" "$locale" "$timeutil"; do
    x86_archive_check_input "$input"
done
cat > "$work/client.c" <<'C'
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <fenv.h>
static int compare_int(const void *a, const void *b)
{
    int x = *(const int *)a, y = *(const int *)b;
    return (x > y) - (x < y);
}
int main(void)
{
    int data[] = {7, 3, 5, 1, 3};
    int key = 5;
    char dest[8] = {0};
    div_t d = div(17, 5);
    int saved = fegetround();
    if (d.quot != 3 || d.rem != 2 || abs(-19) != 19) return 1;
    qsort(data, sizeof(data)/sizeof(data[0]), sizeof(data[0]), compare_int);
    if (data[0] != 1 || data[1] != 3 || data[2] != 3 ||
        data[3] != 5 || data[4] != 7) return 2;
    if (bsearch(&key, data, 5, sizeof(data[0]), compare_int) != &data[3]) return 3;
    memcpy(dest, "minix", 6);
    if (strlen(dest) != 5 || strcmp(dest, "minix") != 0 ||
        memcmp(dest, "minix", 6) != 0) return 4;
    if (difftime((time_t)100, (time_t)40) != 60.0) return 5;
    if (saved < 0 || fesetround(FE_DOWNWARD) != 0) return 6;
    int round = fegetround();
    if (fesetround(saved) != 0 || round != FE_DOWNWARD) return 7;
    return fegetround() != saved;
}
C
for bits in 32 64; do
    case "$bits" in
        32) elf_machine='Intel 80386'; emulation=elf_i386; stdlib_count=13; runtime_count=28; libc_count=327;;
        64) elf_machine='Advanced Micro Devices X86-64'; emulation=elf_x86_64; stdlib_count=12; runtime_count=32; libc_count=326;;
    esac
    x86_archive_model
    objects="$work/objects$bits"
    stage="$work/stage$bits"
    relocated="$work/relocated$bits"
    mkdir "$objects" "$stage" "$stage/lib"
    : > "$work/expected"
    : > "$work/provenance"
    # Preserve the three library boundaries. Only the seven libc
    # component archives become the aggregate libc-components SDK.
    for spec in "$runtime/libc-stdlib.$bits.a:$stdlib_count" \
        "$string/libc-string.$bits.a:58" "$stdio/libc-stdio.$bits.a:102" \
        "$numeric/libc-numeric.$bits.a:62" "$locale/libc-locale.$bits.a:68" \
        "$timeutil/libc-time.$bits.a:6" "$timeutil/libc-utility.$bits.a:18"; do
        archive=${spec%:*}; count=${spec##*:}
        "$target_ar" t "$archive" > "$work/members"
        test "$(wc -l < "$work/members")" -eq "$count"
        while IFS= read -r member; do
            case "$member" in ''|*[!A-Za-z0-9_.-]*|.*|*-*) echo "Unexpected archive member: $member" >&2; exit 1;; *.o) ;; *) exit 1;; esac
            test ! -e "$objects/$member" || { echo "Duplicate libc archive member: $member" >&2; exit 1; }
            "$target_ar" p "$archive" "$member" > "$objects/$member"
            test -s "$objects/$member"
            "${READELF:-readelf}" -h "$objects/$member" > "$work/elf"
            grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
            grep -Eq "Machine:[[:space:]]+$elf_machine" "$work/elf"
            printf '%s\n' "$member" >> "$work/expected"
            printf '%s\t%s\n' "$member" "$archive" >> "$work/provenance"
        done < "$work/members"
    done
    sort "$work/expected" > "$work/expected.sorted"
    test "$(wc -l < "$work/expected.sorted")" -eq "$libc_count"
    # Deterministic ordering from the verified member list, no shell glob
    # can silently drop a member. Inputs are unchanged between assemblies.
    aggregate="$stage/lib/libc-components-sdk.a"
    repeat="$work/repeat$bits.a"
    (
        cd "$objects"
        set --
        while IFS= read -r member; do set -- "$@" "$member"; done < "$work/expected.sorted"
        "$target_ar" crD "$aggregate" "$@"
        "$target_ranlib" -D "$aggregate"
        "$target_ar" crD "$repeat" "$@"
        "$target_ranlib" -D "$repeat"
    )
    cmp "$aggregate" "$repeat"
    "$target_ar" t "$aggregate" > "$work/aggregate.members"
    cmp "$work/expected.sorted" "$work/aggregate.members"
    # Compare each aggregate member byte-for-byte with the original
    # component member; never compare two generated manifest strings alone.
    tab=$(printf '\t')
    while IFS="$tab" read -r member archive; do
        "$target_ar" p "$archive" "$member" > "$work/original.o"
        "$target_ar" p "$aggregate" "$member" > "$work/actual.o"
        cmp "$work/original.o" "$work/actual.o"
    done < "$work/provenance"
    cp "$runtime/compiler-rt.$bits.a" "$stage/lib/libcompiler-rt-components-sdk.a"
    "$target_ar" t "$stage/lib/libcompiler-rt-components-sdk.a" > "$work/runtime.members"
    test "$(wc -l < "$work/runtime.members")" -eq "$runtime_count"
    # Keep fenv in a separate math-provider archive, not in libc.
    mkdir "$work/math$bits"
    cp "$timeutil/fenv.$bits.o" "$work/math$bits/fenv.o"
    (
        cd "$work/math$bits"
        "$target_ar" crD "$stage/lib/libm-rounding-sdk.a" fenv.o
        "$target_ranlib" -D "$stage/lib/libm-rounding-sdk.a"
    )
    "$target_ar" t "$stage/lib/libm-rounding-sdk.a" > "$work/math.members"
    printf 'fenv.o\n' > "$work/math.expected"
    cmp "$work/math.members" "$work/math.expected"
    "$target_ar" p "$stage/lib/libm-rounding-sdk.a" fenv.o > "$work/math.actual"
    cmp "$timeutil/fenv.$bits.o" "$work/math.actual"
    # Move the installation physically and check that all original
    # archives can be read at the new location without path fallback.
    mv "$stage" "$relocated"
    test ! -e "$stage"
    find "$relocated/lib" -type f > "$work/installed-files"
    test "$(wc -l < "$work/installed-files")" -eq 3
    libc="$relocated/lib/libc-components-sdk.a"
    math="$relocated/lib/libm-rounding-sdk.a"
    rt="$relocated/lib/libcompiler-rt-components-sdk.a"
    cmp "$libc" "$repeat"
    cmp "$rt" "$runtime/compiler-rt.$bits.a"
    # Whole-archive partial links compare actual symbol inventories
    # and unresolved names before and after the aggregation.
    "$target_ld" -m "$emulation" -r --whole-archive \
        "$runtime/libc-stdlib.$bits.a" "$string/libc-string.$bits.a" \
        "$stdio/libc-stdio.$bits.a" "$numeric/libc-numeric.$bits.a" \
        "$locale/libc-locale.$bits.a" "$timeutil/libc-time.$bits.a" \
        "$timeutil/libc-utility.$bits.a" "$rt" "$math" --no-whole-archive -o "$work/original.$bits.o"
    "$target_ld" -m "$emulation" -r --whole-archive "$libc" "$rt" "$math" \
        --no-whole-archive -o "$work/aggregate.$bits.o"
    for kind in original aggregate; do
        "${NM:-nm}" -g -P "$work/$kind.$bits.o" > "$work/$kind.raw"
        # Addresses are expected to change when archive members are
        # sorted. Compare name, symbol kind and size (including U entries).
        awk 'NF>=2 {print $1, $2, $4}' "$work/$kind.raw" | sort > "$work/$kind.symbols"
        test -s "$work/$kind.symbols"
    done
    cmp "$work/original.symbols" "$work/aggregate.symbols"
    echo "PASS: ELF$bits relocated component SDK preserves $libc_count libc, $runtime_count runtime and 1 math members"
    # The client links like an ordinary static library consumer. Unlike
    # the complete partial link above, only demanded members may enter it.
    sh releasetools/prepare_x86_model_headers.sh "$bits" "$work/inc$bits"
    x86_archive_compile -U_FORTIFY_SOURCE -ffreestanding -fno-builtin -fno-pie -fno-pic -nostdinc \
        -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -I"$work/inc$bits" -Iminix/include -Iinclude -Isys \
        -isystem "$builtin" -Wall -Wextra -Werror -O2 -c "$work/client.c" -o "$work/client.$bits.o"
    "${NM:-nm}" -u -P "$work/client.$bits.o" > "$work/client-imports"
    for sym in div abs qsort bsearch memcpy strlen strcmp memcmp __difftime50 fegetround fesetround; do
        awk -v sym="$sym" '$1==sym && $2=="U" {ok=1} END{exit !ok}' "$work/client-imports" || { echo "Missing client import: $sym" >&2; exit 1; }
    done
    "$target_ld" -m "$emulation" -r "$work/client.$bits.o" \
        -L "$relocated/lib" --start-group -l:libc-components-sdk.a -l:libm-rounding-sdk.a \
        -l:libcompiler-rt-components-sdk.a --end-group -Map "$work/client.map" -o "$work/client-linked.$bits.o"
    grep -F "$libc(" "$work/client.map" > /dev/null
    grep -F "$math(" "$work/client.map" > /dev/null
    "${NM:-nm}" -u -P "$work/client-linked.$bits.o" > "$work/client-undefined"
    test ! -s "$work/client-undefined" || { cat "$work/client-undefined" >&2; exit 1; }
    "${NM:-nm}" -g -P "$work/client-linked.$bits.o" > "$work/client-symbols"
    for sym in div abs qsort bsearch memcpy strlen strcmp memcmp __difftime50 fegetround fesetround; do
        awk -v sym="$sym" '$1==sym && ($2=="T" || $2=="W") {ok=1} END{exit !ok}' "$work/client-symbols" || { echo "Missing linked provider: $sym" >&2; exit 1; }
    done
    # An unrelated whole-archive member must not be pulled into this
    # ordinary, self-contained client.
    if grep -Eq '^(mbrtowc|strftime|fopen|localtime|_reallocarr) ' "$work/client-symbols"; then
        echo 'Unexpected unrelated member in static client' >&2; exit 1
    fi
    echo "PASS: ELF$bits demand-linked SDK client closed without target OS imports"
    # Negative controls ensure the gate detects missing providers rather
    # than claiming a closed link simply because ld -r returned success.
    "$target_ld" -m "$emulation" -r "$work/client.$bits.o" \
        --start-group "$libc" "$rt" --end-group -o "$work/no-math.$bits.o"
    "${NM:-nm}" -u -P "$work/no-math.$bits.o" > "$work/no-math.imports"
    for sym in fegetround fesetround; do
        awk -v sym="$sym" '$1==sym && $2=="U" {ok=1} END{exit !ok}' "$work/no-math.imports"
    done
    "$target_ld" -m "$emulation" -r "$work/client.$bits.o" \
        --start-group "$math" "$rt" --end-group -o "$work/no-libc.$bits.o"
    "${NM:-nm}" -u -P "$work/no-libc.$bits.o" > "$work/no-libc.imports"
    for sym in qsort bsearch strlen strcmp __difftime50; do
        awk -v sym="$sym" '$1==sym && $2=="U" {ok=1} END{exit !ok}' "$work/no-libc.imports"
    done
    echo "PASS: ELF$bits static SDK closure detects both missing library controls"
    if [ "$native_archive" = yes ]; then
        echo "PASS: actual MINIX Clang + MINIX binutils ELF$bits relocated qualification SDK and demand-linked client"
    fi
    if [ "$bits" -eq 64 ] && [ "$native_archive" = no ]; then
        "${CC:-cc}" -m64 -no-pie "$work/client-linked.$bits.o" -o "$work/client-host"
        "$work/client-host"
        echo 'PASS: host-ABI ELF64 relocated SDK ordinary static client'
    fi
done
