#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$tmp/host/minix" "$tmp/host/sys"
for h in service virtio; do
    ln -s "$PWD/releasetools/virtio-rng-fixture/host.h" "$tmp/host/minix/$h.h"
done
for h in driver type; do
    ln -s "$PWD/releasetools/virtio-gpu-fixture/host.h" "$tmp/host/minix/$h.h"
done
for h in chardriver fb; do
    ln -s "$PWD/minix/include/minix/$h.h" "$tmp/host/minix/$h.h"
done
ln -s "$PWD/minix/include/sys/ioc_fb.h" "$tmp/host/sys/ioc_fb.h"
printf '#include <sys/ioctl.h>\n' >"$tmp/host/sys/ioccom.h"
san=
case ${VIRTIO_GPU_UBSAN:-0} in
0) ;;
1) san='-fsanitize=undefined -fno-sanitize-recover=all';;
*) exit 2;;
esac
"${CC:-cc}" -std=gnu99 -Wall -Wextra -Werror -ffunction-sections -fdata-sections \
    -Wl,--gc-sections -I"$tmp/host" -Ireleasetools -Iminix/lib/libvirtio \
    $san releasetools/test_virtio_gpu_service.c minix/lib/libvirtio/virtio_gpu_core.c \
    -o "$tmp/host-test"
"$tmp/host-test"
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
    ln -s "$PWD/minix/include/minix/ipc_abi/$profile/minix" "$sdk/minix"
    for mode in $modes; do
        flags=
        [ "$mode" != SMP ] || flags='-DCONFIG_SMP -DCONFIG_MAX_CPUS=8'
        "${CC:-cc}" -m"$bits" -std=gnu99 -Wall -Wextra -Werror -ffreestanding -fno-pie \
            -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 $flags \
            -I"$sdk" -Iminix/include -Iinclude -Isys -Iminix -Iminix/lib/libvirtio \
            -c minix/drivers/video/virtio_gpu/virtio_gpu.c -o "$tmp/gpu.o"
        verify_elf "$tmp/gpu.o" "$bits" "$machine"
        echo "PASS: actual VirtIO GPU service object ELF$bits ($profile $mode)"
        "${CC:-cc}" -m"$bits" -std=gnu99 -Wall -Wextra -Werror -ffreestanding -fno-pie \
            -D__minix -D__NetBSD__ -D_MINIX $flags \
            -I"$sdk" -Iminix/include -Iinclude -Isys -Icommon/include -Iminix \
            -c releasetools/virtio_gpu_guest_probe.c -o "$tmp/probe.o"
        verify_elf "$tmp/probe.o" "$bits" "$machine"
        echo "PASS: guest probe object ELF$bits ($profile $mode, not executed)"
    done
done
