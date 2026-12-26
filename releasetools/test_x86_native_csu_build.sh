#!/bin/sh
# Build the complete production CSU object group through its real NBMake
# all target. No executable, native runtime or profiling qualification.
set -eu
[ "$#" -eq 1 ] || [ "$#" -eq 2 ] || {
    echo "usage: $0 NBMAKE [--host-check]" >&2; exit 2
}
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
if [ "$#" -eq 2 ]; then
    [ "$2" = --host-check ] && [ "$native_archive" = no ] || exit 2
    label='host-model GCC'
else
    [ "$native_archive" = yes ] || exit 2
    label='actual MINIX Clang + MINIX binutils'
fi
export_dir=${X86_CSU_EXPORT_DIR:-}
if [ -n "$export_dir" ]; then mkdir "$export_dir"; export_dir=$(cd "$export_dir" && pwd -P); fi
printf '%s\n' crt0.o gcrt0.o crti.o crtn.o crtbegin.o crtend.o sysident.o crtbeginS.o > "$work/manifest"
sort "$work/manifest" > "$work/expected"
for bits in 32 64; do
    case "$bits" in
      32) machine=i386; arch=i386; machdesc='Intel 80386'; emulation=elf_i386;;
      64) machine=amd64; arch=x86_64; machdesc='Advanced Micro Devices X86-64'; emulation=elf_x86_64;;
    esac
    x86_archive_model
    if [ "$native_archive" = yes ]; then
        active_cc=clang; target_objcopy="$binutils/binutils/objcopy"
        test -x "$target_objcopy"
    else
        active_cc=gcc; target_objcopy=${OBJCOPY:-objcopy}
        # CC itself selects the model for both assembly and C recipes.
        model_cc="$model_cc $model_flags"
    fi
    obj="$work/obj$bits"; mkdir "$obj"
    sh releasetools/prepare_x86_model_headers.sh "$bits" "$work/inc$bits"
    csumake()
    {
        MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-nostdinc -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -I$work/inc$bits -I$root/minix/include -I$root/include -I$root/sys -I$root/common/include -isystem $builtin" \
            CFLAGS="-ffreestanding -fno-builtin -fno-stack-protector -std=gnu99 -Wall -Werror -O2" \
            "$nbmake" -m "$root/share/mk" -C "$root/lib/csu" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" USETOOLS=no MKUNPRIVED=yes CC="$model_cc" \
            ACTIVE_CC="$active_cc" LD="$target_ld -m $emulation" \
            OBJCOPY="$target_objcopy" TOOL_GENASSYM="sh $root/usr.bin/genassym/genassym.sh" \
            MKPIE=no MKDEBUG=no "$@"
    }
    test "$(csumake -V '${ARCHDIR}')" = "$root/lib/csu/arch/$arch"
    csumake -V '${OBJS}' > "$work/raw"
    awk '{ for (i=1;i<=NF;i++) print $i }' "$work/raw" > "$work/actual"
    cmp "$work/manifest" "$work/actual"
    csumake -V '${FILES}' > "$work/raw"
    awk '{ for (i=1;i<=NF;i++) print $i }' "$work/raw" > "$work/actual"
    cmp "$work/manifest" "$work/actual"

    # Use the actual all rule, including the production genassym and
    # compiler/relocatable-link/objcopy recipes, not a list of manual commands.
    if ! csumake all > "$work/compile.log" 2>&1; then
        cat "$work/compile.log"; exit 1
    fi
    x86_archive_check_compiles "$work/compile.log" 10
    awk -v cmd="$model_cc " 'index($0,cmd)==1 && index($0," -c "){n++} END{exit n!=10}' "$work/compile.log"
    awk -v cmd="$target_ld -m $emulation -r " 'index($0,cmd)==1{n++} END{exit n!=2}' "$work/compile.log"
    awk -v cmd="$target_objcopy " 'index($0,cmd)==1{n++} END{exit n!=5}' "$work/compile.log"
    test -s "$obj/sysident_assym.h"
    grep -F "$root/lib/csu/common/sysident_assym.cf" "$work/compile.log" >/dev/null
    for f in "$obj"/*.o; do
        test -f "$f"; printf '%s\n' "${f##*/}"
    done > "$work/list"
    sort "$work/list" > "$work/actual"
    cmp "$work/expected" "$work/actual"
    while IFS= read -r name; do
        "${READELF:-readelf}" -h "$obj/$name" > "$work/elf"
        awk -v class="ELF$bits" -v mach="$machdesc" '
            /Class:/ {classes++; if($NF!=class) bad=1}
            /Machine:/ {machines++; sub(/^.*Machine:[[:space:]]*/, ""); if($0!=mach) bad=1}
            /Type:/ {types++; if($2!="REL") bad=1}
            END{exit bad || classes!=1 || machines!=1 || types!=1}
        ' "$work/elf"
    done < "$work/manifest"
    for name in crt0 gcrt0; do
        "${NM:-nm}" -g -P "$obj/$name.o" > "$work/symbols"
        for sym in _start __start ___start; do
            awk -v sym="$sym" '$1==sym && $2=="T"{ok=1} END{exit !ok}' "$work/symbols"
        done
        "${READELF:-readelf}" -sW "$obj/$name.o" > "$work/symbols"
        for sym in environ __progname __ps_strings; do
            awk -v sym="$sym" -v width="$((bits/8))" '
                $8==sym && $3==width && $4=="OBJECT" && $7!="UND"{ok=1}
                END{exit !ok}
            ' "$work/symbols"
        done
        "${NM:-nm}" -u -P "$obj/$name.o" > "$work/$name.imports"
        for sym in main _libc_init _exit exit atexit; do
            awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/$name.imports"
        done
    done
    # gcrt0 must still reference the actual profiling runtime and
    # linker-provided dependencies; no fake implementations are accepted.
    for sym in __eprol __etext _mcleanup monstartup; do
        awk -v sym="$sym" '$1==sym{bad=1} END{exit bad}' "$work/crt0.imports"
        awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/gcrt0.imports"
    done
    "${READELF:-readelf}" -n "$obj/sysident.o" > "$work/notes"
    grep -Eq 'Minix[[:space:]]+0x00000004[[:space:]]+NT_VERSION' "$work/notes"
    if [ -n "$export_dir" ]; then
        mkdir "$export_dir/ELF$bits"
        while IFS= read -r name; do
            cp "$obj/$name" "$export_dir/ELF$bits/$name"
            cmp "$obj/$name" "$export_dir/ELF$bits/$name"
        done < "$work/manifest"
    fi
    echo "PASS: $label ELF$bits complete production CSU all (8 objects; unresolved profiling imports retained)"
done
if [ -n "$export_dir" ] && [ "$native_archive" = yes ]; then
    x86_archive_identity > "$export_dir/native-toolchain"
fi
