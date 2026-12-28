#!/bin/sh
# Compile all actual TTY production sources and run the real copy helper on
# the host, with a controlled safecopy dependency (never a target boot).
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 NBMAKE STAGED_HEADERS" >&2; exit 2; }
nbmake=$(realpath "$1")
headers=$(cd "$2" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
x86_archive_check_input "$headers"
tty=minix/drivers/tty/tty
for bits in 32 64; do
    x86_archive_model
    case "$bits" in 32) machine=i386; arch=i386; emu=elf_i386;; 64) machine=amd64; arch=x86_64; emu=elf_x86_64;; esac
    inc="$headers/ELF$bits"
    query() {
        MAKESYSPATH="$root/share/mk" "$nbmake" -m "$root/share/mk" -C "$root/$1" \
          MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
          MAKECONF=/dev/null USETOOLS=no MINIX_IPC_PAYLOAD="$MINIX_IPC_PAYLOAD" -V "$2"
    }
    compile() {
        x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -nostdinc \
          -I"$inc" -isystem "$builtin" -I"$tty" -I"$root" -Iminix/lib/libsys \
          -ffreestanding -fno-builtin -fno-pie -fno-pic -std=gnu99 -Wall -Werror "$@"
    }
    test "$(query "$tty" '${SRCS}')" = 'console.c keyboard.c rs232.c gop_font.S tty.c tty_output.c'
    test "$(query "$tty" '${LDADD}')" = '-nodefaultlibs -lchardriver -lsys -ltimers -lsys -lminc'
    set --
    for file in $(query "$tty" '${SRCS}'); do
        case "$file" in tty.c|tty_output.c) src="$tty/$file";; *) src="$tty/arch/i386/$file";; esac
        obj="$work/${file%.*}.$bits.o"
        compile "-DGOP_FONT_FILE=\"$root/etc/fonts/cp437.fnt\"" -c "$src" -o "$obj"
        "${READELF:-readelf}" -h "$obj" | grep -Eq "Class:[[:space:]]+ELF$bits"
        set -- "$@" "$obj"
    done
    sources=$(query minix/lib/libsys '${SRCS}')
    for file in sys_in.c sys_out.c sys_voutb.c sys_readbios.c; do
        printf '%s\n' $sources | grep -Fx "$file" >/dev/null
        obj="$work/${file%.c}.$bits.o"
        compile -c "minix/lib/libsys/arch/i386/$file" -o "$obj"
        set -- "$@" "$obj"
    done
    if [ "$native_archive" = yes ]; then emu=$emulation; fi
    "$target_ld" -m "$emu" -r "$@" -o "$work/tty.$bits.rel"
    "${NM:-nm}" -u -P "$work/tty.$bits.rel" > "$work/imports"
    if grep -Eq '^(tty_copy_output|sys_in|sys_out|sys_voutb|sys_readbios|gop_cp437) ' "$work/imports"; then exit 1; fi
    echo "PASS: ELF$bits payload $MINIX_IPC_PAYLOAD production TTY sources, font and PC IPC providers compile and relocate"
    if [ "$native_archive" = no ] && [ "$bits" = 64 ]; then
        compile -c releasetools/test_x86_tty_output.c -o "$work/client.o"
        "${CC:-cc}" -m64 -no-pie "$work/client.o" "$work/tty_output.64.o" "$work/sys_in.64.o" -o "$work/client"
        "$work/client"
        echo 'PASS: actual TTY output helper full-width local buffer, grant errors and failed DEVIO reply'
    fi
done
