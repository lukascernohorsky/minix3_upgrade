#!/bin/sh
# Qualify complete Expat and libintl production archives and ordinary clients.
# Native mode is link-only; the explicit host check cannot satisfy native gates.
set -eu
[ "$#" -eq 3 ] || [ "$#" -eq 4 ] || {
    echo "usage: $0 NBMAKE STRING_ARCHIVES RUNTIME_ARCHIVES [--host-check]" >&2
    exit 2
}
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
string=$(cd "$2" && pwd -P)
runtime=$(cd "$3" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
if [ "$#" -eq 4 ]; then
    [ "$4" = --host-check ] && [ "$native_archive" = no ] || exit 2
    label='host-model GCC'
else
    [ "$native_archive" = yes ] || exit 2
    label='actual MINIX Clang + MINIX binutils'
fi
x86_archive_check_input "$string"
x86_archive_check_input "$runtime"
cat > "$work/expat-client.c" <<'CLIENT'
#include <expat.h>
#include <string.h>
struct counts { unsigned starts, ends, text; };
static void XMLCALL start(void *opaque, const XML_Char *name, const XML_Char **atts)
{
    struct counts *c = opaque;
    if (strcmp(name, "item") == 0 && atts[0] && atts[1] &&
        strcmp(atts[0], "id") == 0 && strcmp(atts[1], "42") == 0) c->starts++;
}
static void XMLCALL end(void *opaque, const XML_Char *name)
{
    struct counts *c = opaque;
    if (strcmp(name, "item") == 0) c->ends++;
}
static void XMLCALL data(void *opaque, const XML_Char *value, int n)
{
    struct counts *c = opaque;
    int i;
    for (i = 0; i < n; i++) if (value[i] == 'x') c->text++;
}
int main(void)
{
    struct counts c = {0, 0, 0};
    const char sample[] = "<item id=\"42\">xxx</item>";
    XML_Parser p = XML_ParserCreate(0);
    if (!p) return 1;
    XML_SetUserData(p, &c);
    XML_SetElementHandler(p, start, end);
    XML_SetCharacterDataHandler(p, data);
    if (XML_Parse(p, sample, 10, 0) != XML_STATUS_OK ||
        XML_Parse(p, sample + 10, sizeof sample - 1 - 10, 1) != XML_STATUS_OK) {
        XML_ParserFree(p);
        return 2;
    }
    XML_ParserFree(p);
    return c.starts != 1 || c.ends != 1 || c.text != 3;
}
CLIENT
cat > "$work/intl-client.c" <<'CLIENT'
#include <libintl.h>
#include <string.h>
int main(void)
{
    const char *name = "ordinary-domain", *path = "/tmp/ordinary-locale";
    if (strcmp(textdomain(name), name) || strcmp(textdomain(0), name)) return 1;
    if (strcmp(bindtextdomain(name, path), path) || strcmp(bindtextdomain(name, 0), path)) return 2;
    if (strcmp(bind_textdomain_codeset(name, "UTF-8"), "UTF-8")) return 3;
    if (strcmp(bind_textdomain_codeset(name, 0), "UTF-8")) return 4;
    return strcmp(textdomain(""), "messages") != 0;
}
CLIENT
for bits in 32 64; do
    case "$bits" in
        32) machine=i386; arch=i386; machdesc='Intel 80386'; emulation=elf_i386;;
        64) machine=amd64; arch=x86_64; machdesc='Advanced Micro Devices X86-64'; emulation=elf_x86_64;;
    esac
    x86_archive_model
    if [ "$native_archive" = yes ]; then
        target_objcopy="$binutils/binutils/objcopy"; active_cc=clang
    else
        target_objcopy=${OBJCOPY:-objcopy}; active_cc=gcc
    fi
    sh releasetools/prepare_x86_model_headers.sh "$bits" "$work/inc$bits"
    # The source-tree include view must represent the public fcntl alias.
    aliases=$(MAKEOBJDIR="$work" MAKESYSPATH="$root/share/mk" \
        "$nbmake" -m "$root/share/mk" -C "$root/sys/sys" \
        MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
        _SRC_TOP_OBJ_="$work" USETOOLS=no -V '${INCSYMLINKS}')
    printf '%s\n' $aliases | awk 'NR%2{src=$0;next} $0=="/usr/include/fcntl.h"{if(src!="sys/fcntl.h")bad=1;seen++} END{exit bad||seen!=1}'
    ln -s "$root/sys/sys/fcntl.h" "$work/inc$bits/fcntl.h"
    cmp "$root/sys/sys/fcntl.h" "$work/inc$bits/fcntl.h"
    for lib in expat intl; do
        case "$lib" in
            expat) count=3; dir=external/mit/expat/lib/libexpat
                dist="$root/external/mit/expat/dist/lib"
                imports='XML_ParserCreate XML_ParserFree XML_Parse XML_SetElementHandler XML_SetCharacterDataHandler XML_SetUserData'
                remaining='__assert13 __time50 free malloc rand realloc srand';;
            intl) count=7; dir=lib/libintl; dist="$root/$dir"
                imports='textdomain bindtextdomain bind_textdomain_codeset'
                remaining='free malloc strdup';;
        esac
        obj="$work/obj$bits-$lib"; mkdir "$obj"
        libmake()
        {
            MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" \
                CPPFLAGS="-I$work/inc$bits -I$root/minix/include -I$root/include -I$root/sys -isystem $builtin" \
                CFLAGS="$model_flags -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" \
                "$nbmake" -m "$root/share/mk" -C "$root/$dir" \
                MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
                _SRC_TOP_OBJ_="$obj" USETOOLS=no MKUNPRIVED=yes \
                CC="$model_cc" ACTIVE_CC="$active_cc" AR="$target_ar" RANLIB="$target_ranlib" \
                OBJCOPY="$target_objcopy" NM="${NM:-nm}" MKPIC=no MKPROFILE=no MKLINT=no \
                LORDER="sh $root/usr.bin/lorder/lorder.sh" TSORT=tsort "$@"
        }
        sources=$(libmake -V '${SRCS}')
        for source in $sources; do
            case "$source" in *.c) ;; *) exit 1;; esac
            printf '%s.o\n' "${source%.c}"
        done | sort > "$work/expected"
        test "$(wc -l < "$work/expected")" -eq "$count"
        sort -u "$work/expected" > "$work/unique"
        cmp "$work/expected" "$work/unique"
        test "$(libmake -V USE_SSP)" = no
        if ! libmake "lib$lib.a" > "$work/compile.log" 2>&1; then cat "$work/compile.log"; exit 1; fi
        x86_archive_check_compiles "$work/compile.log" "$count"
        "$target_ar" t "$obj/lib$lib.a" > "$work/members"
        sort "$work/members" > "$work/members.sorted"
        cmp "$work/expected" "$work/members.sorted"
        "${READELF:-readelf}" -h "$obj/lib$lib.a" > "$work/headers"
        awk -v class="ELF$bits" -v mach="$machdesc" -v n="$count" '
            /Class:/ {classes++; if ($NF!=class) bad=1}
            /Machine:/ {machines++; sub(/^.*Machine:[[:space:]]*/, ""); if ($0!=mach) bad=1}
            END {exit bad || classes!=n || machines!=n}
        ' "$work/headers"
        while IFS= read -r member; do
            test -s "$obj/$member"
            "$target_ar" p "$obj/lib$lib.a" "$member" > "$work/member.o"
            cmp "$obj/$member" "$work/member.o"
        done < "$work/members"
        echo "PASS: $label ELF$bits complete production lib$lib archive ($count objects)"
        x86_archive_compile -U_FORTIFY_SOURCE -ffreestanding -fno-builtin -fno-pie -fno-pic -nostdinc \
            -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -I"$work/inc$bits" -I"$dist" -Iminix/include -Iinclude -Isys \
            -isystem "$builtin" -Wall -Wextra -Werror -O2 -c "$work/$lib-client.c" -o "$work/client.o"
        "${NM:-nm}" -u -P "$work/client.o" > "$work/client.imports"
        for sym in $imports; do
            awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/client.imports"
        done
        "$target_ld" -m "$emulation" -r "$work/client.o" --start-group \
            "$obj/lib$lib.a" "$string/libc-string.$bits.a" "$runtime/compiler-rt.$bits.a" --end-group \
            -Map "$work/client.map" -o "$work/linked.o"
        grep -F "$obj/lib$lib.a(" "$work/client.map" >/dev/null
        "${NM:-nm}" -g -P "$work/linked.o" > "$work/symbols"
        for sym in $imports; do
            awk -v sym="$sym" '$1==sym && ($2=="T" || $2=="W"){ok=1} END{exit !ok}' "$work/symbols"
        done
        "${NM:-nm}" -u -P "$work/linked.o" > "$work/undefined.raw"
        awk '{print $1}' "$work/undefined.raw" | sort > "$work/undefined"
        for sym in $remaining; do printf '%s\n' "$sym"; done | sort > "$work/expected-undefined"
        cmp "$work/undefined" "$work/expected-undefined" || { cat "$work/undefined" >&2; exit 1; }
        "$target_ld" -m "$emulation" -r "$work/client.o" "$string/libc-string.$bits.a" \
            "$runtime/compiler-rt.$bits.a" -o "$work/without.o"
        "${NM:-nm}" -u -P "$work/without.o" > "$work/without.imports"
        for sym in $imports; do
            awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/without.imports"
        done
        echo "PASS: $label ELF$bits lib$lib demand client resolves public providers; exact residual imports and missing-library control verified"
    done
done
