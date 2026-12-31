#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$tmp/host/minix"
for h in service virtio; do
    ln -s "$PWD/releasetools/virtio-rng-fixture/host.h" "$tmp/host/minix/$h.h"
done
ln -s "$PWD/releasetools/virtio-console-fixture/chardriver.h" "$tmp/host/minix/chardriver.h"
san=
case ${VIRTIO_CONSOLE_UBSAN:-0} in
0) ;;
1) san='-fsanitize=undefined -fno-sanitize-recover=all';;
*) exit 2;;
esac
"${CC:-cc}" -std=gnu99 -Wall -Wextra -Werror -ffunction-sections -fdata-sections \
    -Wl,--gc-sections -I"$tmp/host" -Ireleasetools -Iminix/lib/libvirtio \
    $san releasetools/test_virtio_console_service.c minix/lib/libvirtio/virtio_console_core.c \
    -o "$tmp/host-test"
"$tmp/host-test"
"${CC:-cc}" -std=gnu99 -Wall -Wextra -Werror $san \
    releasetools/test_vconsole_tty.c -lutil -o "$tmp/pty-test"
"$tmp/pty-test"
. releasetools/virtio_verify_elf.sh
for profile in legacy amd64-56 amd64-120; do
    case "$profile" in
    legacy) arch=i386; mach=i386; bits=32; machine='Intel 80386'; modes='UP SMP';;
    *) arch=amd64; mach=x86_64; bits=64; machine='Advanced Micro Devices X86-64'; modes=UP;;
    esac
    sdk="$tmp/$profile"
    mkdir -p "$sdk/machine"
    for dir in "sys/arch/$arch/include" "minix/include/arch/$mach/include"; do
        for h in "$PWD/$dir/"*; do ln -sf "$h" "$sdk/machine/${h##*/}"; done
    done
    ln -s "$PWD/sys/arch/$arch/include" "$sdk/$arch"
    ln -s "$PWD/sys/arch/x86/include" "$sdk/x86"
    ln -s "$PWD/sys/sys/stdint.h" "$sdk/stdint.h"
    ln -s "$PWD/sys/sys/fcntl.h" "$sdk/fcntl.h"
    ln -s "$PWD/sys/sys/termios.h" "$sdk/termios.h"
    ln -s "$PWD/minix/include/minix/ipc_abi/$profile/minix" "$sdk/minix"
    for mode in $modes; do
        flags=
        [ "$mode" != SMP ] || flags='-DCONFIG_SMP -DCONFIG_MAX_CPUS=8'
        "${CC:-cc}" -m"$bits" -std=gnu99 -Wall -Wextra -Werror -ffreestanding -fno-pie \
            -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 $flags \
            -I"$sdk" -Iminix/include -Iinclude -Isys -Iminix -Iminix/lib/libvirtio \
            -c minix/drivers/tty/virtio_console/virtio_console.c -o "$tmp/console.o"
        verify_elf "$tmp/console.o" "$bits" "$machine"
        "${CC:-cc}" -m"$bits" -std=gnu99 -Wall -Wextra -Werror -ffreestanding -fno-pie \
            -D__minix -D__NetBSD__ -U__linux__ -I"$sdk" -Iminix/include -Iinclude -Isys -Iminix \
            -c minix/commands/vconsole-tty/vconsole_tty.c -o "$tmp/relay.o"
        verify_elf "$tmp/relay.o" "$bits" "$machine"
        echo "PASS: actual console service and PTY adapter ELF$bits ($profile $mode)"
    done
done
