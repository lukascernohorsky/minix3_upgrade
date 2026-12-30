#!/bin/sh
# Qualify the real shared x86 libminc architecture fragment, not libminc
# as a whole. Native syscall/context providers remain separate prerequisites.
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
sha256_file()
{
    if command -v sha256sum >/dev/null 2>&1; then
        value=$(sha256sum "$1") || return 1; printf '%s\n' "${value%% *}"
    elif command -v sha256 >/dev/null 2>&1; then sha256 -q "$1"
    else return 1
    fi
}
want='strlcpy strncpy byte_swap_2 byte_swap_4 memchr memcmp memcpy memmove memset strcat strchr strcmp strcpy strlen strrchr alloca strncmp'
for name in $want; do printf '%s.o\n' "$name"; done > "$work/fragment-order"
test "$(wc -l < "$work/fragment-order")" -eq 17
sort "$work/fragment-order" > "$work/expected"
for bits in 32 64; do
    case "$bits" in
      32) machine=i386; arch=i386; machdesc='Intel 80386'; emulation=elf_i386
          expected_no=3cb46716603d4a0b46fefeca8c82b25ab8e4df419bdd2c1a137b8b1fc7f9c5b1
          expected_yes=7f576b1a1b6632edd8e858629a79c24190c79f7b7930ec90af981333de7ff0d8
          count_no=142; count_yes=274;;
      64) machine=amd64; arch=x86_64; machdesc='Advanced Micro Devices X86-64'; emulation=elf_x86_64
          expected_no=b3728d101120759121762c1c3c2fed44a4872ac38bc849d4bdc333bb8d9bb213
          expected_yes=dfb3d1bc56d25340435e7c757b5a94f62d0ec53baa062223413fee0b715e2c54
          count_no=139; count_yes=271;;
    esac
    x86_archive_model
    inc="$headers/ELF$bits"
    parentmake()
    {
        MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" -C "$root/minix/lib/libminc" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" USETOOLS=no \
            MAKECONF=/dev/null "$@"
    }
    for mode in no yes; do
        parentmake USE_BITCODE="$mode" -V '${OBJS}' > "$work/raw"
        awk '{for(i=1;i<=NF;i++)print $i}' "$work/raw" > "$work/manifest"
        case "$mode" in no) expected=$expected_no; count=$count_no;; yes) expected=$expected_yes; count=$count_yes;; esac
        test "$(wc -l < "$work/manifest")" -eq "$count"
        test "$(sha256_file "$work/manifest")" = "$expected"
        sort "$work/manifest" | uniq -d > "$work/duplicates"
        test ! -s "$work/duplicates"
    done
    test "$(parentmake USE_BITCODE=no -V '${CPPFLAGS.strlcpy.c}')" = -D_LIBC
    echo "PASS: ELF$bits actual libminc production ordered object manifests ($count_no native, $count_yes bitcode graph; no duplicates)"
    src="$work/src$bits"; obj="$work/obj$bits"; mkdir "$src" "$obj"
    cat > "$src/Makefile" <<MAKE
LIB=minc-arch-sdk
LIBCDIR=$root/lib/libc
LIBCARCHDIR=$root/lib/libc/arch/$arch
LIBCOMMONCDIR=$root/common/lib/libc
LIBCOMMONCARCHDIR=$root/common/lib/libc/arch/$arch
CPPFLAGS=-I$inc -I$root/lib/libc/include -I$root/lib/libc -isystem $builtin -D_LIBMINC
.include <bsd.own.mk>
# The architecture wrapper uses the actual parent's source directory.
# In this isolated component, include the identical shared rule file.
.include "$root/minix/lib/libminc/arch/x86/Makefile.libc.inc"
.include <bsd.lib.mk>
MAKE
    componentmake()
    {
        MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" -C "$src" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" _SRC_TOP_OBJ_="$obj" \
            MAKECONF=/dev/null USETOOLS=no USE_BITCODE=no MKUNPRIVED=yes CC="$model_cc" \
            AR="$target_ar" RANLIB="$target_ranlib" NM="${NM:-nm}" \
            MKPIC=no MKPROFILE=no MKLINT=no LORDER="sh $root/usr.bin/lorder/lorder.sh" TSORT=tsort \
            CFLAGS="$model_flags -ffreestanding -fno-builtin -nostdinc -fno-pie -fno-pic -fno-stack-protector -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -std=gnu99 -Wall -Wextra -Werror -O2" \
            AFLAGS="$model_flags -nostdinc -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE" "$@"
    }
    componentmake -V '${OBJS}' > "$work/raw"
    awk '{for(i=1;i<=NF;i++)print $i}' "$work/raw" > "$work/actual-order"
    cmp "$work/fragment-order" "$work/actual-order"
    if ! componentmake libminc-arch-sdk.a > "$work/compile.log" 2>&1; then cat "$work/compile.log"; exit 1; fi
    x86_archive_check_compiles "$work/compile.log" 17
    archive="$obj/libminc-arch-sdk.a"
    "$target_ar" t "$archive" > "$work/members"
    sort "$work/members" > "$work/sorted"
    cmp "$work/expected" "$work/sorted"
    for name in $want; do
        case "$name" in
          strlcpy|strncpy) input="$root/common/lib/libc/string/$name.c";;
          byte_swap_2|byte_swap_4) input="$root/common/lib/libc/arch/$arch/gen/$name.S";;
          alloca) input="$root/lib/libc/arch/$arch/gen/$name.S";;
          strncmp) input="$root/lib/libc/arch/$arch/string/$name.S";;
          *) input="$root/common/lib/libc/arch/$arch/string/$name.S";;
        esac
        test -f "$input"
        test "$(grep -F -c "$input" "$work/compile.log")" -ge 1
        "$target_ar" p "$archive" "$name.o" > "$work/member.o"
        cmp "$obj/$name.o" "$work/member.o"
        "${READELF:-readelf}" -h "$work/member.o" > "$work/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
        grep -Eq "Machine:[[:space:]]+$machdesc" "$work/elf"
        grep -Eq "Type:[[:space:]]+REL" "$work/elf"
    done
    echo "PASS: $label ELF$bits shared production libminc architecture archive (17 objects; no execution)"
done
