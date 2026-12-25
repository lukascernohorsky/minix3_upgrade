#!/bin/sh
# Build ordinary libc string component from real source selection in bsd.lib.mk.
# This is a host-compiler data-model qualification, not a MINIX runtime test.
set -eu
[ "$#" -ge 1 ] && [ "$#" -le 2 ] || { echo "usage: $0 PATH_TO_NBMAKE [NEW_ARCHIVE_DIRECTORY]" >&2; exit 2; }
archive_dir=
if [ "$#" -eq 2 ]; then
    mkdir "$2"
    archive_dir=$(cd "$2" && pwd -P)
fi
[ "$(uname -m)" = x86_64 ] || exit 2
native_archive=${X86_NATIVE_NBMAKE_ARCHIVES:-no}
case "$native_archive" in
    no)
        for value in "${X86_TARGET_CLANG:-}" "${X86_BINUTILS32:-}" "${X86_BINUTILS64:-}"; do
            [ -z "$value" ] || { echo "Production string host lane must use host tools" >&2; exit 2; }
        done;;
    yes)
        test -n "${X86_TARGET_CLANG:-}" &&
        test -n "${X86_BINUTILS32:-}" && test -n "${X86_BINUTILS64:-}" || {
            echo "Native string archive requires actual target Clang and both MINIX binutils" >&2; exit 2;
        };;
    *) exit 2;;
esac
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
cd "$(dirname "$0")/.."
root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
asm='strlen strcmp strncmp strchr strrchr strcat strcpy memchr memcpy memmove memset swab'
portable='strcspn strspn strsep strpbrk strnlen strchrnul strstr strlcpy strlcat strncat strncpy memcmp memmem'
local_c='memccpy memrchr mempcpy strtok strtok_r strnstr stpcpy stpncpy strmode'
wide='wcscat wcschr wcscmp wcscpy wcscspn wcslcat wcslcpy wcslen wcsncat wcsnlen wcsncmp wcsncpy wcspbrk wcsrchr wcsspn wcsstr wcstok wcswcs wmemchr wmemcmp wmemcpy wmemmove wmempcpy wmemset'
cat > "$work/client.c" <<'C'
#include <string.h>
#include <wchar.h>
#include <unistd.h>
#include <sys/stat.h>
typedef char target_wchar_is_32_bits[(sizeof(wchar_t) == 4) ? 1 : -1];
int main(void)
{
    const char s[] = "red green blue";
    char buf[64], words[] = "red,green,blue", *p = words;
    char tok[] = "red,green", rtok[] = "blue,green", *save = NULL;
    const wchar_t ws[] = L"\u010cau sv\u011bt";
    wchar_t wb[64], wt[] = L"\u010cau,sv\u011bt", *wlast = NULL;
    if (strlen(s) != 14 || strnlen(s, 3) != 3 || strcmp(s,s) || strncmp(s,"red",3)) return 1;
    if (strcmp("a","b") >= 0 || strncmp("a","b",1) >= 0) return 2;
    if (strchr(s,'g') != s+4 || strrchr(s,'e') != s+13 || strchrnul(s,'x') != s+14) return 3;
    if (strstr(s,"green") != s+4 || strpbrk(s,"bg") != s+4 || strspn(s,"red") != 3 || strcspn(s," ") != 3) return 4;
    if (strcmp(strsep(&p,","),"red") || strcmp(strsep(&p,","),"green") || strcmp(strsep(&p,","),"blue") || p) return 5;
    if (strcpy(buf,"red") != buf || strcat(buf," green") != buf || strcmp(buf,"red green")) return 6;
    if (strlcpy(buf,"red",sizeof(buf)) != 3 || strlcat(buf," green",sizeof(buf)) != 9 || strcmp(buf,"red green")) return 7;
    if (strncpy(buf,"red",sizeof(buf)) != buf || strncat(buf," green",6) != buf || strcmp(buf,"red green")) return 8;
    if (memset(buf,0,sizeof(buf)) != buf || memcpy(buf,s,sizeof(s)) != buf || memcmp(buf,s,sizeof(s))) return 9;
    if (memchr(buf,'g',sizeof(s)) != buf+4 || memmove(buf+1,buf,4) != buf+1 || memcmp(buf+1,"red ",4)) return 10;
    if (memccpy(buf,"red",'e',3) != buf+2 || memcmp(buf,"re",2)) return 11;
    if (memrchr(s,'e',14) != s+13 || mempcpy(buf,s,sizeof(s)) != buf+sizeof(s) || strcmp(buf,s)) return 12;
    if (strcmp(strtok(tok,","),"red") || strcmp(strtok(NULL,","),"green") || strtok(NULL,",")) return 13;
    if (strcmp(strtok_r(rtok,",",&save),"blue") || strcmp(strtok_r(NULL,",",&save),"green") || strtok_r(NULL,",",&save)) return 14;
    if (strnstr(s,"green",9) != s+4 || memmem(s,14,"green",5) != s+4 || stpcpy(buf,"red") != buf+3 || strcmp(buf,"red")) return 15;
    if (stpncpy(buf,"red",8) != buf+3 || strcmp(buf,"red")) return 16;
    swab("abcd",buf,4);
    if (memcmp(buf,"badc",4)) return 17;
    strmode(S_IFREG | 0644,buf);
    if (strcmp(buf,"-rw-r--r-- ")) return 18;
    if (wcslen(ws) != 8 || wcsnlen(ws,3) != 3 || wcscmp(ws,ws) || wcsncmp(ws,L"\u010cau",3)) return 19;
    if (wcscmp(L"a",L"b") >= 0 || wcsncmp(L"a",L"b",1) >= 0) return 20;
    if (wcschr(ws,L's') != ws+4 || wcsrchr(ws,L'\u011b') != ws+6 || wcspbrk(ws,L"sv") != ws+4) return 21;
    if (wcsstr(ws,L"sv\u011bt") != ws+4 || wcswcs(ws,L"sv\u011bt") != ws+4 || wcscspn(ws,L" ") != 3 || wcsspn(ws,L"\u010cau") != 3) return 22;
    if (wcscmp(wcstok(wt,L",",&wlast),L"\u010cau") || wcscmp(wcstok(NULL,L",",&wlast),L"sv\u011bt") || wcstok(NULL,L",",&wlast)) return 23;
    if (wcscpy(wb,L"\u010cau") != wb || wcscat(wb,L" sv\u011bt") != wb || wcscmp(wb,ws)) return 24;
    if (wcslcpy(wb,L"\u010cau",64) != 3 || wcslcat(wb,L" sv\u011bt",64) != 8 || wcscmp(wb,ws)) return 25;
    if (wcsncpy(wb,L"\u010cau",64) != wb || wcsncat(wb,L" sv\u011bt",5) != wb || wcscmp(wb,ws)) return 26;
    if (wmemset(wb,0,64) != wb || wmemcpy(wb,ws,9) != wb || wmemcmp(wb,ws,9)) return 27;
    if (wmemchr(wb,L's',9) != wb+4 || wmemmove(wb+1,wb,4) != wb+1 || wmemcmp(wb+1,L"\u010cau ",4)) return 28;
    if (wmempcpy(wb,ws,9) != wb+9 || wmemcmp(wb,ws,9)) return 29;
    return 0;
}
C
for bits in 32 64; do
    case "$bits" in
        32) model=i386; machine=i386; elf_machine='Intel 80386'; emulation=elf_i386;;
        64) model=x86_64; machine=amd64; elf_machine='Advanced Micro Devices X86-64'; emulation=elf_x86_64;;
    esac
    model_cc="${CC:-cc}"
    model_flags="-m$bits -D__minix"
    target_ar=${AR:-ar}
    target_ranlib=${RANLIB:-ranlib}
    target_ld=${LD:-ld}
    if [ "$native_archive" = yes ]; then
        case "$bits" in
            32) triple=i586-elf32-minix; binutils=$X86_BINUTILS32; emulation=elf_i386_minix;;
            64) triple=x86_64-elf64-minix; binutils=$X86_BINUTILS64; emulation=elf_x86_64_minix;;
        esac
        model_cc="$X86_TARGET_CLANG -target $triple -fintegrated-as"
        model_flags=
        target_ar="$binutils/binutils/ar"
        target_ranlib="$binutils/binutils/ranlib"
        target_ld="$binutils/ld/ld-new"
        for exe in "$target_ar" "$target_ranlib" "$target_ld"; do test -x "$exe"; done
        builtin=${X86_TARGET_BUILTIN_INC:?Specify target builtin headers}
        test -f "$builtin/stdbool.h"
        "$X86_TARGET_CLANG" -target "$triple" -dM -E -x c /dev/null > "$work/target-macros"
        grep -Fx '#define __minix__ 3' "$work/target-macros"
        grep -Fx "#define __SIZEOF_POINTER__ $((bits / 8))" "$work/target-macros"
    else
        builtin=$("${CC:-cc}" "-m$bits" -print-file-name=include)
    fi
    compile_client()
    {
        if [ "$native_archive" = yes ]; then
            "$X86_TARGET_CLANG" -target "$triple" -fintegrated-as "$@"
        else
            "${CC:-cc}" "-m$bits" -D__minix "$@"
        fi
    }
    sh releasetools/prepare_x86_model_headers.sh "$bits" "$work/inc$bits"
    src="$work/src$bits"; obj="$work/obj$bits"
    mkdir "$src" "$obj"
    cat > "$src/Makefile" <<MAKE
LIB=libc-string-sdk
LIBCDIR=$root/lib/libc
ARCHDIR=$root/lib/libc/arch/$model
LIBC_MACHINE_ARCH=$model
LIBC_MACHINE_CPU=$model
__MINIX=yes
.include <bsd.own.mk>
.include "$root/common/lib/libc/Makefile.inc"
.include "$root/lib/libc/string/Makefile.inc"
.PATH: $root/lib/libc/string
.for check_file in \${SRCS:M*.S} \${NO_SRCS}
unwanted_file := \${SRCS:M\${check_file:.S=.c}}
.if "\${unwanted_file}" != ""
SRCS := \${SRCS:N\${unwanted_file}}
.endif
.endfor
WANT=$asm $portable $local_c $wide
QUALIFIED_SRCS:=
.for f in \${WANT}
QUALIFIED_SRCS:= \${QUALIFIED_SRCS} \${SRCS:M\${f}.c} \${SRCS:M\${f}.S}
.endfor
SRCS:= \${QUALIFIED_SRCS}
.include <bsd.lib.mk>
MAKE
    string_make()
    {
        MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" "$nbmake" \
            -m "$root/share/mk" -C "$src" MACHINE="$machine" MACHINE_ARCH="$model" \
            NETBSDSRCDIR="$root" _SRC_TOP_OBJ_="$obj" USETOOLS=no MKUNPRIVED=yes \
            CC="$model_cc" AR="$target_ar" RANLIB="$target_ranlib" NM="${NM:-nm}" \
            MKPIC=no MKPROFILE=no MKLINT=no LORDER="sh $root/usr.bin/lorder/lorder.sh" TSORT=tsort \
            CFLAGS="$model_flags -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D_LIBC -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" \
            AFLAGS="$model_flags -ffreestanding -fno-pic -fno-pie -D_LIBC -D__NetBSD__ -D_MINIX" \
            CPPFLAGS="-I$work/inc$bits -I$root/minix/include -I$root/include -I$root/sys -I$root/lib/libc/include -I$root/common/lib/libc/arch/$model/string -isystem $builtin" "$@"
    }
    { for name in $asm; do printf '%s.S\n' "$name"; done; for name in $portable $local_c $wide; do printf '%s.c\n' "$name"; done; } | sort > "$work/expected-sources"
    sources=$(string_make -V SRCS)
    printf '%s\n' $sources | sort > "$work/actual-sources"
    cmp "$work/expected-sources" "$work/actual-sources"
    # Verify the actual compile input, not just the SRCS declaration: NBMake
    # resolves memcmp.o through the architecture .PATH.S despite memcmp.c
    # being the manifest entry. A sparse checkout must not silently use C.
    if ! string_make liblibc-string-sdk.a > "$work/compile.log" 2>&1; then
        cat "$work/compile.log"; exit 1
    fi
    cat "$work/compile.log"
    for name in $asm $portable $local_c $wide; do
        case "$name" in
            strncmp|swab) input="$root/lib/libc/arch/$model/string/$name.S";;
            memcmp) input="$root/common/lib/libc/arch/$model/string/$name.S";;
            *) case " $local_c $wide " in
                *" $name "*) input="$root/lib/libc/string/$name.c";;
                *) case " $asm " in
                *" $name "*) input="$root/common/lib/libc/arch/$model/string/$name.S";;
                *) input="$root/common/lib/libc/string/$name.c";;
                esac;;
            esac;;
        esac
        test "$(grep -F -c "$input -o $name.o" "$work/compile.log")" -eq 1 || {
            echo "Actual compile input differs: $input" >&2; exit 1;
        }
    done
    archive="$obj/liblibc-string-sdk.a"
    "$target_ar" t "$archive" > "$work/members"
    sort "$work/members" > "$work/members.sorted"
    sed 's/\.[cS]$/.o/' "$work/expected-sources" | sort > "$work/members.expected"
    cmp "$work/members.expected" "$work/members.sorted"
    while read -r member; do
        "${READELF:-readelf}" -h "$obj/$member" > "$work/header"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/header"
        grep -Eq "Machine:[[:space:]]+$elf_machine" "$work/header"
    done < "$work/members"
    # This bare test client checks the ordinary symbol ABI, not the separate
    # fortified libc wrappers. Some host GCC builds inject _FORTIFY_SOURCE;
    # undefine it for this fixture only, not for production archive objects.
    compile_client -U_FORTIFY_SOURCE -ffreestanding -fno-builtin -fno-pie -fno-pic -nostdinc \
        -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -I"$work/inc$bits" -Iminix/include -Iinclude -Isys \
        -isystem "$builtin" -Wall -Wextra -Werror -O2 -c "$work/client.c" -o "$work/client.$bits.o"
    "$target_ld" -m "$emulation" -r "$work/client.$bits.o" --whole-archive "$archive" --no-whole-archive -o "$work/linked.$bits.o"
    "${NM:-nm}" -u "$work/linked.$bits.o" > "$work/undefined"
    if test -s "$work/undefined"; then cat "$work/undefined"; exit 1; fi
    "${NM:-nm}" -g -P "$work/linked.$bits.o" > "$work/symbols"
    for name in $asm $portable $local_c $wide; do
        awk -v sym="$name" '$1==sym && ($2=="T" || $2=="W") {ok=1} END{exit !ok}' "$work/symbols"
    done
    printf 'PASS: ELF%s production string component (%s objects), exact manifest and closed link\n' "$bits" "$(wc -l < "$work/members" | tr -d '[:space:]')"
    if test -n "$archive_dir"; then
        cp "$archive" "$archive_dir/libc-string.$bits.a"
    fi
    if [ "$native_archive" = yes ]; then
        echo "PASS: actual MINIX Clang + MINIX binutils ELF$bits production NBMake narrow and wide string archive"
    fi
    if [ "$native_archive" = no ] && test "$bits" = 64; then
        "${CC:-cc}" -m64 -no-pie "$work/linked.$bits.o" -o "$work/host"
        "$work/host"
        echo 'PASS: host-ABI ELF64 production string narrow/wide text and copy operations'
    fi
done
x86_archive_export
