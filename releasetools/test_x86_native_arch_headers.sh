#!/bin/sh
# Stage the actual nbmake architecture header manifests into a private SDK.
# This is a partial, copied header stage: not nbmake includes, a complete
# SDK, installed userland, or a full native release.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 PATH_TO_NBMAKE" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
case "${X86_BINUTILS32:-}:${X86_BINUTILS64:-}" in
    :) ;;
    :*|*:) echo "Specify both MINIX binutils directories" >&2; exit 2;;
esac

for bits in 32 64; do
    case "$bits" in
      32) model=i386; machine=i386; triple=i586-elf32-minix; width=4; emulation=elf_i386;;
      64) model=x86_64; machine=amd64; triple=x86_64-elf64-minix; width=8; emulation=elf_x86_64;;
    esac
    target_ld=${LD:-ld}
    if [ -n "${X86_BINUTILS32:-}" ]; then
        case "$bits" in
          32) target_ld="$X86_BINUTILS32/ld/ld-new"; emulation=elf_i386_minix;;
          64) target_ld="$X86_BINUTILS64/ld/ld-new"; emulation=elf_x86_64_minix;;
        esac
        test -x "$target_ld"
    fi
    sdk="$work/sdk$bits"
    mkdir -p "$sdk/usr/include/sys" "$work/obj$bits"
    inc="$sdk/usr/include"
    query()
    {
        dir=$1
        shift
        MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" -C "$root/$dir" \
            MACHINE="$machine" MACHINE_ARCH="$model" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$work/obj$bits" USETOOLS=no "$@"
    }
    count=0
    stage_manifest()
    {
        dir=$1 expected=$2
        dest=$(query "$dir" -V INCSDIR)
        test "$dest" = "$expected"
        files=$(query "$dir" -V '${INCS}')
        test -n "$files"
        mkdir -p "$sdk$dest"
        for file in $files; do
            test -f "$root/$dir/$file"
            test ! -e "$sdk$dest/$file"
            cp "$root/$dir/$file" "$sdk$dest/$file"
            cmp "$root/$dir/$file" "$sdk$dest/$file"
            test ! -L "$sdk$dest/$file"
            count=$((count+1))
        done
    }
    stage_manifest "sys/arch/$machine/include" "/usr/include/$machine"
    stage_manifest "minix/include/arch/$model/include" "/usr/include/$machine"
    stage_manifest sys/arch/x86/include /usr/include/x86
    test "$(query sys/arch -V '${SUBDIR}')" = "$machine"
    set -- $(query sys/arch -V '${INCSYMLINKS}')
    test "$#" -eq 4
    test "$1" = "$machine" && test "$2" = /usr/include/machine
    test "$3" = machine/float.h && test "$4" = /usr/include/float.h
    ln -s "$1" "$sdk$2"
    ln -s "$3" "$sdk$4"
    test "$(readlink "$inc/machine")" = "$machine"
    test "$(readlink "$inc/float.h")" = machine/float.h

    # The MI sys/stdint.h and root alias are selected by the native
    # manifest too; other MI headers are still supplied by the source tree.
    sys_headers=$(query sys/sys -V '${INCS}')
    case " $sys_headers " in *" stdint.h "*) ;; *) exit 1;; esac
    test "$(query sys/sys -V INCSDIR)" = /usr/include/sys
    sys_links=$(query sys/sys -V '${INCSYMLINKS}')
    case " $sys_links " in *" sys/stdint.h /usr/include/stdint.h "*) ;; *) exit 1;; esac
    cp sys/sys/stdint.h "$inc/sys/stdint.h"
    cmp sys/sys/stdint.h "$inc/sys/stdint.h"
    ln -s sys/stdint.h "$inc/stdint.h"

    compile()
    {
        if [ -n "${X86_TARGET_CLANG:-}" ]; then
            "$X86_TARGET_CLANG" -target "$triple" -fintegrated-as \
                -ffreestanding -fno-builtin -nostdinc -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
                "-I$inc" -Iminix/include -Iinclude -Isys -Icommon/include -Ilib/libc/include "$@"
        else
            "${CC:-cc}" "-m$bits" -ffreestanding -fno-builtin -nostdinc \
                -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
                "-I$inc" -Iminix/include -Iinclude -Isys -Icommon/include -Ilib/libc/include "$@"
        fi
    }
    cat > "$work/client.c" <<'CLIENT'
#include <stdint.h>
#include <float.h>
#include <string.h>
#include <machine/archconst.h>
char native_pointer_width[sizeof(void *)];
char native_uintptr_width[sizeof(uintptr_t)];
char native_default_hz[DEFAULT_HZ];
size_t ordinary_copy(char *out, const char *in, size_t size)
{
    return strlcpy(out, in, size);
}
CLIENT
    compile -std=gnu99 -Wall -Wextra -Werror -O2 -c "$work/client.c" -o "$work/client.$bits.o"
    compile -std=gnu99 -Wall -Wextra -Werror -O2 -D_LIBC \
        -c common/lib/libc/string/strlcpy.c -o "$work/strlcpy.$bits.o"
    "$target_ld" -m "$emulation" -r "$work/client.$bits.o" "$work/strlcpy.$bits.o" -o "$work/linked.$bits.o"
    "${READELF:-readelf}" -h "$work/linked.$bits.o" > "$work/header"
    grep -Eq "Class:[[:space:]]+ELF$bits" "$work/header"
    grep -Eq "Type:[[:space:]]+REL" "$work/header"
    "${READELF:-readelf}" -sW "$work/linked.$bits.o" > "$work/symbols"
    for sym in native_pointer_width native_uintptr_width; do
        awk -v sym="$sym" -v width="$width" '$8==sym && $3==width && $4=="OBJECT" && $7!="UND" {ok=1} END {exit !ok}' "$work/symbols"
    done
    awk '$8=="native_default_hz" && $3==60 && $4=="OBJECT" && $7!="UND" {ok=1} END {exit !ok}' "$work/symbols"
    awk '$8=="strlcpy" && $4=="FUNC" && $7!="UND" {ok=1} END {exit !ok}' "$work/symbols"
    echo "PASS: ELF$bits copied $count manifest-selected architecture headers, stdint alias, and ordinary libc source"
done
