#!/bin/sh
# Build real locale, ctype and multibyte conversion providers. No locale
# loader, target stdio, OS backend or target client is executed on the host.
set -eu
[ "$#" -eq 5 ] || [ "$#" -eq 6 ] || { echo "usage: $0 NBMAKE STRING_ARCHIVES STDIO_ARCHIVES COMPILER_RT_ARCHIVES NUMERIC_ARCHIVES [OUTPUT_ARCHIVES]" >&2; exit 2; }
[ "$(uname -m)" = x86_64 ] || exit 2
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
string_dir=$(cd "$2" && pwd -P)
stdio_dir=$(cd "$3" && pwd -P)
runtime_dir=$(cd "$4" && pwd -P)
numeric_dir=$(cd "$5" && pwd -P)
archive_dir=
if [ "$#" -eq 6 ]; then mkdir -p "$6"; archive_dir=$(cd "$6" && pwd -P); fi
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
x86_archive_check_input "$numeric_dir"
locale='__mb_cur_max _wctrans _wctype c16rtomb c32rtomb c8rtomb dummy_lc_collate duplocale fix_grouping freelocale generic_lc_all global_locale iswctype_mb localeconv mbrtoc16 mbrtoc32 mbrtoc8 multibyte_amd1 multibyte_c90 newlocale nl_langinfo rune runetable setlocale wcscoll wcsftime wcsxfrm'
citrus='citrus_lc_ctype citrus_lc_monetary citrus_lc_numeric citrus_lc_time citrus_lc_messages citrus_ctype citrus_ctype_fallback citrus_none citrus_bcs citrus_bcs_strtol citrus_bcs_strtoul citrus_csmapper citrus_db citrus_db_hash citrus_esdb citrus_hash citrus_iconv citrus_lookup citrus_mapper citrus_memstream citrus_mmap citrus_module citrus_stdenc'
gen='ctype_ isctype tolower_ toupper_ isascii toascii errlist'
string='strcasestr strcoll strxfrm wcscasecmp wcsncasecmp strdup strndup wcsdup strerror_r'
common='strcasecmp strncasecmp'
want="$locale $citrus $gen $string $common"
for name in $want; do printf '%s.c\n' "$name"; done | sort > "$work/expected-sources"
test "$(wc -l < "$work/expected-sources")" -eq 68
cat > "$work/client.c" <<'C'
#include <limits.h>
#include <locale.h>
#include <langinfo.h>
#include <ctype.h>
#include <wchar.h>
#include <wctype.h>
#include <string.h>
int ordinary_locale(const char *text, const wchar_t *wide)
{
    wchar_t result = 0;
    char output[MB_LEN_MAX];
    mbstate_t state = {0};
    const struct lconv *conv = localeconv();
    if (!conv || !nl_langinfo(CODESET)) return -1;
    if (mbrtowc(&result,text,1,&state) == (size_t)-1) return -1;
    if (wcrtomb(output,result,&state) == (size_t)-1) return -1;
    return isalpha((unsigned char)text[0]) + iswalpha(result) +
        strcoll(text,"abc") + wcscoll(wide,L"abc") +
        strcasecmp(text,"ABC") + wcscasecmp(wide,L"ABC");
}
C
for bits in 32 64; do
    case "$bits" in
        32) model=i386; machine=i386; elf_machine='Intel 80386'; emulation=elf_i386;;
        64) model=x86_64; machine=amd64; elf_machine='Advanced Micro Devices X86-64'; emulation=elf_x86_64;;
    esac
    x86_archive_model
    sh releasetools/prepare_x86_model_headers.sh "$bits" "$work/inc$bits"
    ln -s "$root/sys/sys/fcntl.h" "$work/inc$bits/fcntl.h"
    src="$work/src$bits"; obj="$work/obj$bits"
    mkdir "$src" "$obj"
    cat > "$src/Makefile" <<MAKE
LIB=libc-locale-sdk
LIBCDIR=$root/lib/libc
ARCHDIR=$root/lib/libc/arch/$model
LIBC_MACHINE_ARCH=$model
LIBC_MACHINE_CPU=$model
RUMPRUN=no
__MINIX=yes
CPPFLAGS=-I$work/inc$bits -I$root/minix/include -I$root/include -I$root/sys -I$root/lib/libc/include -I$root/lib/libc/locale -I$root/lib/libc/citrus -I$root/lib/libc/gen -I$root/common/lib/libc/stdlib -isystem $builtin
.include <bsd.own.mk>
.include "$root/common/lib/libc/Makefile.inc"
.include "$root/lib/libc/gen/Makefile.inc"
.include "$root/lib/libc/citrus/Makefile.inc"
.include "$root/lib/libc/locale/Makefile.inc"
.include "$root/lib/libc/string/Makefile.inc"
.PATH: $root/lib/libc/locale $root/lib/libc/citrus $root/lib/libc/gen $root/lib/libc/string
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
# All selected sources are C; unrelated assembler lint stubs are excluded.
DPSRCS:= \${DPSRCS:NLint*}
LSRCS:= \${LSRCS:NLint*}
.include <bsd.lib.mk>
MAKE
    locale_make()
    {
        MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" "$nbmake" \
            -m "$root/share/mk" -C "$src" MACHINE="$machine" MACHINE_ARCH="$model" \
            NETBSDSRCDIR="$root" _SRC_TOP_OBJ_="$obj" USETOOLS=no MKUNPRIVED=yes \
            CC="$model_cc" AR="$target_ar" RANLIB="$target_ranlib" NM="${NM:-nm}" \
            MKPIC=no MKPROFILE=no MKLINT=no LORDER="sh $root/usr.bin/lorder/lorder.sh" TSORT=tsort \
            CFLAGS="$model_flags -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D_LIBC -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" "$@"
    }
    sources=$(locale_make -V SRCS)
    printf '%s\n' $sources | sort > "$work/actual-sources"
    cmp "$work/expected-sources" "$work/actual-sources"
    flags=$(locale_make -V '${CPPFLAGS}')
    case " $flags " in *' -DWITH_RUNE '*) ;; *) echo 'Missing production WITH_RUNE flag' >&2; exit 1;; esac
    if ! locale_make liblibc-locale-sdk.a > "$work/compile.log" 2>&1; then
        cat "$work/compile.log"; exit 1
    fi
    x86_archive_check_compiles "$work/compile.log" 68
    archive="$obj/liblibc-locale-sdk.a"
    "$target_ar" t "$archive" > "$work/members"
    sort "$work/members" > "$work/members.sorted"
    sed 's/\.c$/.o/' "$work/expected-sources" | sort > "$work/members.expected"
    cmp "$work/members.expected" "$work/members.sorted"
    while read -r member; do
        name=${member%.o}
        case " $locale " in *" $name "*) input="$root/lib/libc/locale/$name.c";;
            *) case " $citrus " in *" $name "*) input="$root/lib/libc/citrus/$name.c";;
                *) case " $gen " in *" $name "*) input="$root/lib/libc/gen/$name.c";;
                    *) case " $string " in *" $name "*) input="$root/lib/libc/string/$name.c";;
                        *) input="$root/common/lib/libc/string/$name.c";; esac;; esac;; esac;; esac
        test "$(grep -F -c "$input -o $member" "$work/compile.log")" -eq 1 || { echo "Actual compile input differs: $input" >&2; exit 1; }
        "${READELF:-readelf}" -h "$obj/$member" > "$work/header"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/header"
        grep -Eq "Machine:[[:space:]]+$elf_machine" "$work/header"
    done < "$work/members"
    x86_archive_compile -U_FORTIFY_SOURCE -ffreestanding -fno-builtin -fno-pie -fno-pic -nostdinc \
        -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -I"$work/inc$bits" -Iminix/include -Iinclude -Isys \
        -isystem "$builtin" -Wall -Wextra -Werror -O2 -c "$work/client.c" -o "$work/client.$bits.o"
    "$target_ld" -m "$emulation" -r "$work/client.$bits.o" --whole-archive "$archive" --no-whole-archive -o "$work/locale.$bits.o"
    "${NM:-nm}" -g -P "$work/locale.$bits.o" > "$work/symbols"
    for name in localeconv_l mbrtowc_l wcrtomb_l mbrlen_l wcsrtombs_l wcstombs_l btowc_l wctob_l isalpha_l isdigit_l isspace_l iswalnum_l iswdigit_l iswspace_l iswxdigit_l isxdigit_l strcoll_l wcscoll wcscasecmp strcasecmp mbrtoc32 c32rtomb strdup strndup wcsdup strerror_r; do
        awk -v sym="$name" '$1==sym && ($2=="T" || $2=="W") {ok=1} END{exit !ok}' "$work/symbols"
    done
    string_archive="$string_dir/libc-string.$bits.a"
    stdio_archive="$stdio_dir/libc-stdio.$bits.a"
    runtime_archive="$runtime_dir/compiler-rt.$bits.a"
    numeric_archive="$numeric_dir/libc-numeric.$bits.a"
    for spec in "$string_archive:58" "$stdio_archive:102" "$numeric_archive:62"; do
        path=${spec%:*}; count=${spec##*:}
        "$target_ar" t "$path" > "$work/dep-members"
        test "$(wc -l < "$work/dep-members")" -eq "$count"
    done
    "$target_ld" -m "$emulation" -r --whole-archive "$stdio_archive" "$string_archive" "$numeric_archive" "$runtime_archive" --no-whole-archive -o "$work/baseline.$bits.o"
    "$target_ld" -m "$emulation" -r "$work/client.$bits.o" --whole-archive "$stdio_archive" "$string_archive" "$numeric_archive" "$runtime_archive" "$archive" --no-whole-archive -o "$work/combined.$bits.o"
    "${NM:-nm}" -u -P "$work/baseline.$bits.o" > "$work/before.raw"
    "${NM:-nm}" -u -P "$work/combined.$bits.o" > "$work/after.raw"
    awk 'NF>1 {print $1}' "$work/before.raw" | sort -u > "$work/before"
    awk 'NF>1 {print $1}' "$work/after.raw" | sort -u > "$work/after"
    test -s "$work/before" && test -s "$work/after"
    comm -23 "$work/before" "$work/after" > "$work/resolved"
    comm -13 "$work/before" "$work/after" > "$work/new"
    printf '%s\n' _ctype_tab_ _lc_global_locale _mb_cur_max_l _strcoll_l _strdup _strerror_r btowc_l isalnum_l isdigit_l isspace_l iswalnum_l iswdigit_l iswspace_l iswxdigit_l isxdigit_l localeconv_l mbrlen mbrlen_l mbrtowc mbrtowc_l mbsrtowcs_l wcrtomb wcrtomb_l wcsrtombs_l wcstombs_l wctob_l | sort > "$work/expected-resolved"
    printf '%s\n' _mmap _munmap _strftime_l environ issetugid mmap munmap sysconf | sort > "$work/expected-new"
    cmp "$work/resolved" "$work/expected-resolved"
    cmp "$work/new" "$work/expected-new"
    echo "Resolved ELF$bits target imports from real locale archive:"
    cat "$work/resolved"
    echo "New ELF$bits transitive target imports from real locale archive:"
    cat "$work/new"
    echo "Remaining ELF$bits external target imports ($(wc -l < "$work/after" | tr -d '[:space:]')):"
    cat "$work/after"
    printf 'PASS: ELF%s locale + numeric + stdio + string + compiler-rt resolved 26 original imports and closed Citrus dependencies\n' "$bits"
    printf 'PASS: ELF%s production locale and multibyte component (%s objects), exact manifest, target typed client and dependency inventory\n' "$bits" "$(wc -l < "$work/members" | tr -d '[:space:]')"
    if [ -n "$archive_dir" ]; then cp "$archive" "$archive_dir/libc-locale.$bits.a"; fi
    if [ "$native_archive" = yes ]; then
        echo "PASS: actual MINIX Clang + MINIX binutils ELF$bits production NBMake locale archive"
    fi
done
x86_archive_export
