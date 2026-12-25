#!/bin/sh
# Build and link the actual target numeric conversion components. This is a
# production-source host cross-build, not execution of MINIX locale or stdio.
set -eu
[ "$#" -ge 4 ] && [ "$#" -le 5 ] || { echo "usage: $0 NBMAKE STRING_ARCHIVES STDIO_ARCHIVES COMPILER_RT_ARCHIVES [NEW_NUMERIC_ARCHIVE_DIRECTORY]" >&2; exit 2; }
archive_dir=
if [ "$#" -eq 5 ]; then
    mkdir "$5"
    archive_dir=$(cd "$5" && pwd -P)
fi
[ "$(uname -m)" = x86_64 ] || exit 2
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
string_dir=$(cd "$2" && pwd -P)
stdio_dir=$(cd "$3" && pwd -P)
runtime_dir=$(cd "$4" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
x86_archive_mode
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_check_input "$string_dir"
x86_archive_check_input "$stdio_dir"
x86_archive_check_input "$runtime_dir"
gdtoa='strtof strtold_px strtopx strtod dtoa ldtoa hdtoa gdtoa dmisc gethex gmisc hd_init hexnan misc smisc strtodg sum ulp strtord'
wide='wcstol wcstoll wcstoimax wcstoul wcstoull wcstoumax wcstod wcstof wcstold'
local_c='strtol strtoq strtouq strtonum atof atoi atol atoll'
common_c='strtoi strtou strtoimax strtoll strtoul strtoull strtoumax'
class_common="infinityf_ieee754 infinity_ieee754 fpclassifyf_ieee754 fpclassifyd_ieee754 isinff_ieee754 isinfd_ieee754 isnanf_ieee754 isnand_ieee754 isfinitef_ieee754 isfinited_ieee754 signbitf_ieee754 signbitd_ieee754 signbitl_ieee754"
class_arch="nanf infinityl fpclassifyl isfinitel isinfl isnanl"
want="$gdtoa $wide $local_c $common_c $class_common $class_arch"
for name in $want; do printf '%s.c\n' "$name"; done | sort > "$work/expected-sources"
test "$(wc -l < "$work/expected-sources")" -eq 62
cat > "$work/client.c" <<'C'
#include <stdlib.h>
#include <inttypes.h>
#include <wchar.h>
/* Typed ordinary conversion client; partial link only, no host execution. */
long double ordinary_numbers(void)
{
    char *end;
    wchar_t *wend;
    long double f = strtold("12.5", &end);
    f += strtod("3.5", &end) + strtof("2.5", &end);
    f += strtoimax("17", &end, 10) + strtol("18", &end, 10);
    f += wcstold(L"4.25", &wend) + wcstod(L"5.25", &wend);
    f += wcstoumax(L"42", &wend, 10) + wcstol(L"19", &wend, 10);
    return f;
}
C
for bits in 32 64; do
    case "$bits" in
        32) model=i386; machine=i386; elf_machine='Intel 80386'; emulation=elf_i386;;
        64) model=x86_64; machine=amd64; elf_machine='Advanced Micro Devices X86-64'; emulation=elf_x86_64;;
    esac
    x86_archive_model
    sh releasetools/prepare_x86_model_headers.sh "$bits" "$work/inc$bits"
    src="$work/src$bits"; obj="$work/obj$bits"
    mkdir "$src" "$obj"
    cat > "$src/Makefile" <<MAKE
LIB=libc-numeric-sdk
LIBCDIR=$root/lib/libc
ARCHDIR=$root/lib/libc/arch/$model
LIBC_MACHINE_ARCH=$model
LIBC_MACHINE_CPU=$model
RUMPRUN=no
USE_JEMALLOC=no
__MINIX=yes
CPPFLAGS=-I$work/inc$bits -I$root/minix/include -I$root/include -I$root/sys -I$root/lib/libc/include -I$root/lib/libc/gdtoa -I$root/lib/libc/locale -I$root/common/lib/libc/stdlib -isystem $builtin
.include <bsd.own.mk>
.include "$root/common/lib/libc/Makefile.inc"
.include "$root/lib/libc/gen/Makefile.inc"
.include "$root/lib/libc/gdtoa/Makefile.inc"
.include "$root/lib/libc/locale/Makefile.inc"
.include "$root/lib/libc/stdlib/Makefile.inc"
.PATH: $root/lib/libc/gdtoa $root/lib/libc/locale $root/lib/libc/stdlib $root/lib/libc/gen
.for check_file in \${SRCS:M*.S} \${NO_SRCS}
unwanted_file := \${SRCS:M\${check_file:.S=.c}}
.if "\${unwanted_file}" != ""
SRCS := \${SRCS:N\${unwanted_file}}
.endif
.endfor
WANT=$want
QUALIFIED_SRCS:=
.for f in \${WANT}
QUALIFIED_SRCS:= \${QUALIFIED_SRCS} \${SRCS:M\${f}.c} \${SRCS:M\${f}.S}
.endfor
SRCS:= \${QUALIFIED_SRCS}
# All selected sources are C; unrelated arch assembler lint stubs
# belong to excluded objects and must not be generated for this component.
DPSRCS:= \${DPSRCS:NLint*}
LSRCS:= \${LSRCS:NLint*}
.include <bsd.lib.mk>
MAKE
    numeric_make()
    {
        MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" "$nbmake" \
            -m "$root/share/mk" -C "$src" MACHINE="$machine" MACHINE_ARCH="$model" \
            NETBSDSRCDIR="$root" _SRC_TOP_OBJ_="$obj" USETOOLS=no MKUNPRIVED=yes \
            CC="$model_cc" AR="$target_ar" RANLIB="$target_ranlib" NM="${NM:-nm}" \
            MKPIC=no MKPROFILE=no MKLINT=no LORDER="sh $root/usr.bin/lorder/lorder.sh" TSORT=tsort \
            CFLAGS="$model_flags -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D_LIBC -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" "$@"
    }
    sources=$(numeric_make -V SRCS)
    printf '%s\n' $sources | sort > "$work/actual-sources"
    cmp "$work/expected-sources" "$work/actual-sources"
    flags=$(numeric_make -V '${CPPFLAGS}')
    case " $flags " in *' -DHonor_FLT_ROUNDS '*) ;; *) echo 'Missing production gdtoa rounding flags' >&2; exit 1;; esac
    case " $flags " in *" -I$root/lib/libc/arch/$model/gdtoa "*) ;; *) echo 'Missing target gdtoa headers' >&2; exit 1;; esac
    if ! numeric_make liblibc-numeric-sdk.a > "$work/compile.log" 2>&1; then
        tail -80 "$work/compile.log"; exit 1
    fi
    x86_archive_check_compiles "$work/compile.log" 62
    archive="$obj/liblibc-numeric-sdk.a"
    "$target_ar" t "$archive" > "$work/members"
    sort "$work/members" > "$work/members.sorted"
    sed 's/\.c$/.o/' "$work/expected-sources" | sort > "$work/members.expected"
    cmp "$work/members.expected" "$work/members.sorted"
    while read -r member; do
        name=${member%.o}
        case " $class_arch " in *" $name "*) input="$root/lib/libc/arch/$model/gen/$name.c";;
            *) case " $class_common " in *" $name "*) input="$root/lib/libc/gen/$name.c";;
                *) case " $gdtoa " in *" $name "*) input="$root/lib/libc/gdtoa/$name.c";;
            *) case " $wide " in *" $name "*) input="$root/lib/libc/locale/$name.c";;
                *) case " $local_c " in *" $name "*) input="$root/lib/libc/stdlib/$name.c";;
                    *) input="$root/common/lib/libc/stdlib/$name.c";; esac;; esac;; esac;; esac;; esac
        test "$(grep -F -c "$input -o $member" "$work/compile.log")" -eq 1 || { echo "Actual compile input differs: $input" >&2; exit 1; }
        "${READELF:-readelf}" -h "$obj/$member" > "$work/header"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/header"
        grep -Eq "Machine:[[:space:]]+$elf_machine" "$work/header"
    done < "$work/members"
    x86_archive_compile -U_FORTIFY_SOURCE -ffreestanding -fno-builtin -fno-pie -fno-pic -nostdinc \
        -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -I"$work/inc$bits" -Iminix/include -Iinclude -Isys \
        -isystem "$builtin" -Wall -Wextra -Werror -O2 -c "$work/client.c" -o "$work/client.$bits.o"
    "$target_ld" -m "$emulation" -r "$work/client.$bits.o" --whole-archive "$archive" --no-whole-archive -o "$work/numeric.$bits.o"
    "${NM:-nm}" -g -P "$work/numeric.$bits.o" > "$work/symbols"
    for name in __dtoa __freedtoa __hdtoa __hldtoa __ldtoa strtod strtof strtold strtoimax strtoumax strtoi strtou strtol wcstold wcstod wcstof wcstoimax wcstoumax wcstol __fpclassifyd __fpclassifyf __fpclassifyl; do
        awk -v sym="$name" '$1==sym && ($2=="T" || $2=="W") {ok=1} END{exit !ok}' "$work/symbols"
    done
    string_archive="$string_dir/libc-string.$bits.a"
    stdio_archive="$stdio_dir/libc-stdio.$bits.a"
    "$target_ar" t "$string_archive" > "$work/string-members"
    "$target_ar" t "$stdio_archive" > "$work/stdio-members"
    test "$(wc -l < "$work/string-members")" -eq 58
    test "$(wc -l < "$work/stdio-members")" -eq 102
    "$target_ld" -m "$emulation" -r --whole-archive "$stdio_archive" "$string_archive" --no-whole-archive -o "$work/baseline.$bits.o"
    "$target_ld" -m "$emulation" -r "$work/client.$bits.o" --whole-archive "$stdio_archive" "$string_archive" "$archive" --no-whole-archive -o "$work/combined.$bits.o"
    "${NM:-nm}" -u -P "$work/baseline.$bits.o" > "$work/before.raw"
    "${NM:-nm}" -u -P "$work/combined.$bits.o" > "$work/after.raw"
    awk 'NF>1 {print $1}' "$work/before.raw" | sort -u > "$work/before"
    awk 'NF>1 {print $1}' "$work/after.raw" | sort -u > "$work/after"
    test -s "$work/before" && test -s "$work/after"
    comm -23 "$work/before" "$work/after" > "$work/resolved"
    comm -13 "$work/before" "$work/after" > "$work/new"
    echo "Resolved ELF$bits target imports from real numeric archive:"
    cat "$work/resolved"
    echo "New ELF$bits transitive target imports from real numeric archive:"
    cat "$work/new"
    # Verify these are actual resolved imports, not a change in the client.
    printf '%s\n' __dtoa __freedtoa __hdtoa __hldtoa __ldtoa _strtod_l _strtof_l _strtoi _strtoimax_l _strtold_l _strtoumax_l _wcstod_l _wcstof_l _wcstold_l wcstoimax_l wcstoumax_l | sort > "$work/expected-resolved"
    cmp "$work/resolved" "$work/expected-resolved"
    runtime_archive="$runtime_dir/compiler-rt.$bits.a"
    "$target_ar" t "$runtime_archive" > "$work/runtime-members"
    case "$bits" in
        32) test "$(wc -l < "$work/runtime-members")" -eq 28; printf '%s\n' __divdi3 __moddi3 __udivdi3 __umoddi3 > "$work/expected-arithmetic";;
        64) test "$(wc -l < "$work/runtime-members")" -eq 32; : > "$work/expected-arithmetic";;
    esac
    "$target_ld" -m "$emulation" -r "$work/client.$bits.o" --whole-archive "$stdio_archive" "$string_archive" "$archive" "$runtime_archive" --no-whole-archive -o "$work/combined-runtime.$bits.o"
    "${NM:-nm}" -u -P "$work/combined-runtime.$bits.o" > "$work/runtime.raw"
    awk 'NF>1 {print $1}' "$work/runtime.raw" | sort -u > "$work/after-runtime"
    comm -23 "$work/after" "$work/after-runtime" > "$work/resolved-runtime"
    comm -13 "$work/after" "$work/after-runtime" > "$work/new-runtime"
    cmp "$work/resolved-runtime" "$work/expected-arithmetic"
    test ! -s "$work/new-runtime"
    comm -13 "$work/before" "$work/after-runtime" > "$work/new-final"
    printf '%s\n' fegetround wcstombs_l > "$work/expected-new"
    cmp "$work/new-final" "$work/expected-new"
    echo "Remaining ELF$bits external target imports ($(wc -l < "$work/after-runtime" | tr -d '[:space:]')):"
    cat "$work/after-runtime"
    printf 'PASS: ELF%s numeric + stdio + string + compiler-rt target link resolved sixteen original imports and closed arithmetic dependencies\n' "$bits"
    if test -n "$archive_dir"; then
        cp "$archive" "$archive_dir/libc-numeric.$bits.a"
    fi
    printf 'PASS: ELF%s production numeric conversion archive (%s objects), exact manifest, target typed client and dependency inventory\n' "$bits" "$(wc -l < "$work/members" | tr -d '[:space:]')"
    if [ "$native_archive" = yes ]; then
        echo "PASS: actual MINIX Clang + MINIX binutils ELF$bits production NBMake numeric archive"
    fi
done
x86_archive_export
