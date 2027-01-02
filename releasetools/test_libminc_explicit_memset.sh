#!/bin/sh
# Verify the existing NetBSD clearing primitive from the actual libminc
# recipe and symbol resolution for all new real callers. No guest or
# device operation; only an ordinary local buffer is cleared.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 NBMAKE" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
cd "$(dirname "$0")/.."; root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
. releasetools/virtio_verify_elf.sh
cc=${CC:-cc}
for bits in 32 64; do
    case "$bits" in
      32) machine=i386; arch=i386; desc='Intel 80386'; emu=elf_i386;;
      64) machine=amd64; arch=x86_64; desc='Advanced Micro Devices X86-64'; emu=elf_x86_64;;
    esac
    sdk="$work/sdk$bits"; obj="$work/obj$bits"
    sh releasetools/prepare_x86_model_headers.sh "$bits" "$sdk"
    mkdir "$obj"
    builtin=$("$cc" -m"$bits" -print-file-name=include)
    flags="-nostdinc -I$sdk -I$root/minix/include -I$root/include -I$root/sys -I$root/lib/libc/include -I$root/lib/libc -isystem $builtin -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -D_LIBMINC"
    MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" CPPFLAGS="$flags" \
        CFLAGS='-ffreestanding -fno-builtin -fno-pie -fno-pic -fno-stack-protector -std=gnu99 -Wall -Wextra -Werror -O2' \
        "$nbmake" -m "$root/share/mk" -C "$root/minix/lib/libminc" MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
        _SRC_TOP_OBJ_="$obj" MAKECONF=/dev/null USETOOLS=no USE_BITCODE=no MKUNPRIVED=yes CC="$cc -m$bits -D__minix" ACTIVE_CC=gcc \
        explicit_memset.o > "$work/build.log" 2>&1 || { cat "$work/build.log"; exit 1; }
    grep -F "$root/common/lib/libc/string/explicit_memset.c" "$work/build.log" >/dev/null
    verify_elf "$obj/explicit_memset.o" "$bits" "$desc"
    nm -g -P "$obj/explicit_memset.o" > "$work/symbols"
    awk '$1=="explicit_memset" && ($2=="T" || $2=="W") {n++} END{exit n!=1}' "$work/symbols"
    awk '$1=="memset" && $2=="U" {n++} END{exit n!=1}' "$work/symbols"
    # Real target objects, not a local mock replacing entropy erasure.
    for src in minix/drivers/system/random/virtio_entropy.c minix/drivers/system/virtio_rng/virtio_rng.c minix/drivers/storage/virtio_scsi/virtio_scsi.c; do
        name=$(basename "$src" .c)
        "$cc" -m"$bits" -std=gnu99 -fno-builtin -ffreestanding -fno-pie -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 \
            -I"$sdk" -Iminix/include -Iinclude -Isys -Iminix -Iminix/lib/libvirtio -c "$src" -o "$obj/$name.o"
        nm -u -P "$obj/$name.o" > "$work/imports"
        awk '$1=="explicit_memset" && $2=="U" {n++} END{exit n!=1}' "$work/imports"
        ld -m "$emu" -r "$obj/$name.o" "$obj/explicit_memset.o" -o "$obj/$name.rel"
        nm -u -P "$obj/$name.rel" > "$work/imports"
        if grep -Eq '^explicit_memset[[:space:]]+U' "$work/imports"; then exit 1; fi
        verify_elf "$obj/$name.rel" "$bits" "$desc"
    done
    echo "PASS: ELF$bits actual libminc explicit_memset resolves random, RNG and SCSI caller objects (relocatable only)"
    if [ "$bits" = 64 ]; then
        cat > "$work/buffer.c" <<'C'
#include <stddef.h>
#include <string.h>
int main(void)
{
    unsigned char bytes[34];
    unsigned i;
    for (i=0;i<sizeof(bytes);++i) bytes[i]= (unsigned char)(i+1);
    if (explicit_memset(bytes+1, 0, sizeof(bytes)-2) != bytes+1) return 1;
    if (bytes[0]!=1 || bytes[33]!=34) return 2;
    for (i=1;i<33;++i) if(bytes[i]) return 3;
    if (explicit_memset(bytes, 0xa5, sizeof(bytes)) != bytes) return 4;
    for(i=0;i<sizeof(bytes);++i) if(bytes[i]!=0xa5) return 5;
    return 0;
}
C
        "$cc" -m64 -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -nostdinc -I"$sdk" -Iminix/include -Iinclude -Isys -isystem "$builtin" \
            -fno-builtin -O2 -Wall -Wextra -Werror -c "$work/buffer.c" -o "$obj/buffer.o"
        "$cc" -m64 -no-pie "$obj/buffer.o" "$obj/explicit_memset.o" -o "$obj/buffer"
        "$obj/buffer"
        echo 'PASS: actual optimized explicit_memset ordinary buffer bounds and return value (host only)'
    fi
done
