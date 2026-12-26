#!/bin/sh
# Build the existing portable libc pattern and directory components via NBMake.
# OS, allocator and thread providers are not replaced or executed.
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
regex='regcomp regerror regexec regfree regsub'
gen='alphasort closedir fnmatch getcwd glob initdir opendir readdir rewinddir scandir seekdir telldir'
want="$regex $gen"
for name in $want; do printf '%s.c\n' "$name"; done | sort > "$work/expected"
test "$(wc -l < "$work/expected")" -eq 17
sed 's/\.c$/.o/' "$work/expected" > "$work/expected-members"
printf '%s\n' __alphasort30 __glob30 __globfree30 __opendir30 __readdir30 \
    __scandir30 closedir fnmatch getcwd regcomp regexec regfree regnsub \
    rewinddir seekdir telldir | sort > "$work/expected-imports"
cat > "$work/client.c" <<'C'
#include <dirent.h>
#include <fnmatch.h>
#include <glob.h>
#include <regex.h>
#include <unistd.h>
int path_client(const char *);
int path_client(const char *pattern)
{
    regex_t r;
    regmatch_t m[1];
    glob_t g;
    char cwd[512], replacement[32];
    DIR *d;
    struct dirent **entries;
    int rc = regcomp(&r, pattern, REG_EXTENDED);
    if (rc) return rc;
    rc = regexec(&r, "ordinary", 1, m, 0);
    if (!rc) (void)regnsub(replacement, sizeof replacement, "ordinary", m, "&");
    regfree(&r);
    if (fnmatch(pattern, "ordinary", 0) != 0) return 1;
    if (glob(pattern, 0, 0, &g) == 0) globfree(&g);
    if (!getcwd(cwd, sizeof cwd)) return 2;
    d = opendir(cwd);
    if (!d) return 3;
    long pos = telldir(d);
    (void)readdir(d);
    seekdir(d, pos);
    rewinddir(d);
    if (closedir(d)) return 4;
    return scandir(cwd, &entries, 0, alphasort);
}
C
for bits in 32 64; do
    case "$bits" in
        32) machine=i386; arch=i386; machdesc='Intel 80386'; emulation=elf_i386;;
        64) machine=amd64; arch=x86_64; machdesc='Advanced Micro Devices X86-64'; emulation=elf_x86_64;;
    esac
    x86_archive_model
    inc="$headers/ELF$bits"
    for h in regex.h dirent.h glob.h fnmatch.h unistd.h; do cmp "$root/include/$h" "$inc/$h"; done
    src="$work/src$bits"; obj="$work/obj$bits"; mkdir "$src" "$obj"
    cat > "$src/Makefile" <<MAKE
LIB=libc-path-sdk
LIBCDIR=$root/lib/libc
ARCHDIR=$root/lib/libc/arch/$arch
LIBC_MACHINE_ARCH=$arch
LIBC_MACHINE_CPU=$arch
RUMPRUN=no
__MINIX=yes
CPPFLAGS=-I$inc -I$root/lib/libc/include -I$root/lib/libc/gen -I$root/lib/libc/regex -isystem $builtin
.include <bsd.own.mk>
.include "$root/lib/libc/gen/Makefile.inc"
.include "$root/lib/libc/regex/Makefile.inc"
.PATH: $root/lib/libc/gen $root/lib/libc/regex
WANT=$want
QUALIFIED_SRCS:=
.for f in \${WANT}
QUALIFIED_SRCS:= \${QUALIFIED_SRCS} \${SRCS:M\${f}.c}
.endfor
SRCS:= \${QUALIFIED_SRCS}
DPSRCS:= \${DPSRCS:NLint*}
LSRCS:= \${LSRCS:NLint*}
.include <bsd.lib.mk>
MAKE
    pathmake()
    {
        MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" "$nbmake" \
            -m "$root/share/mk" -C "$src" MACHINE="$machine" MACHINE_ARCH="$arch" \
            NETBSDSRCDIR="$root" _SRC_TOP_OBJ_="$obj" USETOOLS=no MKUNPRIVED=yes \
            CC="$model_cc" AR="$target_ar" RANLIB="$target_ranlib" NM="${NM:-nm}" \
            MKPIC=no MKPROFILE=no MKLINT=no LORDER="sh $root/usr.bin/lorder/lorder.sh" TSORT=tsort \
            CFLAGS="$model_flags -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D_LIBC -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Wno-unused-parameter -Werror -O2" "$@"
    }
    pathmake -V SRCS > "$work/raw"
    awk '{for(i=1;i<=NF;i++)print $i}' "$work/raw" | sort > "$work/actual"
    cmp "$work/expected" "$work/actual"
    flags=$(pathmake -V '${CPPFLAGS}')
    case " $flags " in *' -DPOSIX_MISTAKE '*) ;; *) exit 1;; esac
    if ! pathmake liblibc-path-sdk.a > "$work/compile.log" 2>&1; then
        cat "$work/compile.log"; exit 1
    fi
    x86_archive_check_compiles "$work/compile.log" 17
    archive="$obj/liblibc-path-sdk.a"
    "$target_ar" t "$archive" > "$work/members"
    sort "$work/members" > "$work/sorted"
    cmp "$work/expected-members" "$work/sorted"
    while IFS= read -r member; do
        name=${member%.o}
        case " $regex " in *" $name "*) input="$root/lib/libc/regex/$name.c";; *) input="$root/lib/libc/gen/$name.c";; esac
        test "$(grep -F -c "$input -o $member" "$work/compile.log")" -eq 1
        "$target_ar" p "$archive" "$member" > "$work/member.o"
        cmp "$obj/$member" "$work/member.o"
        "${READELF:-readelf}" -h "$work/member.o" > "$work/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
        grep -Eq "Machine:[[:space:]]+$machdesc" "$work/elf"
        grep -Eq "Type:[[:space:]]+REL" "$work/elf"
    done < "$work/members"
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -nostdinc \
        "-I$inc" -isystem "$builtin" -std=gnu99 -Wall -Wextra -Werror \
        -ffreestanding -fno-builtin -fno-pie -fno-pic -fno-stack-protector -O2 \
        -c "$work/client.c" -o "$work/client.o"
    "$target_ld" -m "$emulation" -r "$work/client.o" -o "$work/without.o"
    "${NM:-nm}" -u -P "$work/without.o" > "$work/before"
    "$target_ld" -m "$emulation" -r "$work/client.o" "$archive" -o "$work/linked.o"
    "${NM:-nm}" -u -P "$work/linked.o" > "$work/after"
    "${NM:-nm}" -g -P "$work/linked.o" > "$work/syms"
    awk '{print $1}' "$work/before" | sort > "$work/imports"
    cmp "$work/expected-imports" "$work/imports"
    while IFS= read -r sym; do
        awk -v sym="$sym" '$1==sym && ($2=="T" || $2=="W"){ok=1} END{exit !ok}' "$work/syms"
        if awk -v sym="$sym" '$1==sym{found=1}END{exit !found}' "$work/after"; then exit 1; fi
    done < "$work/imports"
    # Retain actual OS and heap providers as unresolved; no substitute symbols.
    for sym in malloc free; do
        awk -v sym="$sym" '$1==sym{ok=1} END{exit !ok}' "$work/after"
    done
    test -s "$work/after"
    echo "PASS: $label ELF$bits production libc pattern and directory archive (17 objects), staged client and missing-library control (OS imports retained)"
done
