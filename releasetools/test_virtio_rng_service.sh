#!/bin/sh
# Host runtime fixture and actual MINIX objects (not a guest build).
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$tmp/host/minix" "$tmp/host/sys" "$tmp/host/kernel"
for h in service drivers virtio safecopies; do
    ln -s "$PWD/releasetools/virtio-rng-fixture/host.h" "$tmp/host/minix/$h.h"
done
ln -s "$PWD/releasetools/virtio-rng-fixture/endian.h" "$tmp/host/sys/endian.h"
ln -s "$PWD/sys/sys/sha2.h" "$tmp/host/sys/sha2.h"
touch "$tmp/host/kernel/const.h" "$tmp/host/namespace.h"
san=
case ${VIRTIO_RNG_UBSAN:-0} in
0) ;;
1) san='-fsanitize=undefined -fno-sanitize-recover=all';;
*) exit 2;;
esac
"${CC:-cc}" -std=gnu99 -ffunction-sections -fdata-sections -Wl,--gc-sections \
    -include stdint.h -DHAVE_SYS_ENDIAN_H=1 -I"$tmp/host" -Iminix/lib/libvirtio \
    $san releasetools/test_virtio_rng_service.c minix/lib/libvirtio/virtio_rng_core.c \
    common/lib/libc/hash/sha2/sha2.c \
    minix/drivers/system/random/aes/rijndael_api.c \
    minix/drivers/system/random/aes/rijndael_alg.c -o "$tmp/host-test"
"$tmp/host-test"
. releasetools/virtio_verify_elf.sh
build_objects()
{
    arch=$1; bits=$2; profile=$3; mode=$4; mach=$5
    sdk="$tmp/$arch-$profile"
    mkdir -p "$sdk/machine"
    for dir in "sys/arch/$arch/include" "minix/include/arch/$mach/include"; do
        for h in "$PWD/$dir/"*; do ln -sf "$h" "$sdk/machine/${h##*/}"; done
    done
    ln -sfn "$PWD/sys/arch/$arch/include" "$sdk/$arch"
    ln -sfn "$PWD/sys/arch/x86/include" "$sdk/x86"
    ln -sfn "$PWD/sys/sys/stdint.h" "$sdk/stdint.h"
    ln -sfn "$PWD/minix/include/minix/ipc_abi/$profile/minix" "$sdk/minix"
    flags=
    [ "$mode" != SMP ] || flags='-DCONFIG_SMP -DCONFIG_MAX_CPUS=8'
    for src in minix/drivers/system/virtio_rng/virtio_rng.c \
        minix/drivers/system/random/virtio_entropy.c \
        minix/drivers/system/random/main.c minix/drivers/system/random/random.c \
        minix/lib/libvirtio/virtio_rng_core.c; do
        obj="$tmp/$(basename "$src").o"
        "${CC:-cc}" -m"$bits" -std=gnu99 -fno-builtin -ffreestanding -fno-pie \
            -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 $flags \
            -I"$sdk" -Iminix/include -Iinclude -Isys -Iminix -Iminix/lib/libvirtio \
            -c "$src" -o "$obj"
        machine='Intel 80386'
        [ "$bits" = 32 ] || machine='Advanced Micro Devices X86-64'
        verify_elf "$obj" "$bits" "$machine"
    done
    echo "PASS: actual RNG and random service objects ELF$bits ($profile $mode)"
}
build_objects i386 32 legacy UP i386
build_objects i386 32 legacy SMP i386
build_objects amd64 64 amd64-56 UP x86_64
build_objects amd64 64 amd64-120 UP x86_64
