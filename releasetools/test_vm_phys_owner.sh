#!/bin/sh
# Real allocator/registry/mmap/AVL object link on each supported IPC profile.
# Linux host fixture only, no MINIX guest or emulated hardware.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
vm=minix/servers/vm
cc=${CC:-cc}
build()
{
    arch=$1; bits=$2; profile=$3; mode=$4; mach=$5
    sdk="$tmp/$arch-$profile-$mode"
    mkdir -p "$sdk/machine"
    for dir in "sys/arch/$arch/include" "minix/include/arch/$mach/include"; do
        for h in "$root/$dir/"*; do ln -sf "$h" "$sdk/machine/${h##*/}"; done
    done
    ln -sfn "$root/sys/arch/$arch/include" "$sdk/$arch"
    ln -sfn "$root/sys/arch/x86/include" "$sdk/x86"
    ln -sfn "$root/sys/sys/stdint.h" "$sdk/stdint.h"
    ln -sfn "$root/sys/sys/fcntl.h" "$sdk/fcntl.h"
    ln -sfn "$root/minix/include/minix/ipc_abi/$profile/minix" "$sdk/minix"
    flags=
    [ "$mode" != SMP ] || flags='-DCONFIG_SMP -DCONFIG_MAX_CPUS=8'
    compile()
    {
        "$cc" -m"$bits" -std=gnu99 -O2 -Werror -fno-builtin -ffreestanding \
            -fno-pie -fno-stack-protector -fcommon -ffunction-sections -fdata-sections \
            -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 $flags \
            -I"$sdk" -Iminix/include -Iinclude -Isys -Iminix -I"$vm" \
            -I"$vm/arch/$mach" "$@"
    }
    objects=
    for src in "$vm/alloc.c" "$vm/phys_owner.c" "$vm/mmap.c" "$vm/regionavl.c" "$vm/acl.c" "$vm/dma_lease.c" "$vm/dma_lease_vm.c" releasetools/test_vm_phys_owner.c; do
        obj="$sdk/$(basename "$src" .c).o"
        compile -c "$src" -o "$obj"
        objects="$objects $obj"
    done
    compile -c "$vm/exit.c" -o "$sdk/exit.o"
    objects="$objects $sdk/exit.o"
    compile -c "$vm/rs.c" -o "$sdk/rs.o"
    emu=elf_i386; [ "$bits" = 32 ] || emu=elf_x86_64
    ld -m "$emu" -e _start --gc-sections -o "$sdk/test" $objects
    readelf -h "$sdk/test" | grep -Eq "Class:[[:space:]]+ELF$bits"
    echo "PASS: actual VM allocator/registry/mmap/AVL link and exit/RS objects ELF$bits ($profile $mode)"
    if [ "$bits" = 32 ]; then
        if command -v qemu-i386 >/dev/null 2>&1; then
            qemu-i386 "$sdk/test"
        elif "$sdk/test" > "$sdk/run.log" 2>&1; then :
        else
            rc=$?
            if [ "$rc" = 126 ] && grep -qi 'exec format error' "$sdk/run.log"; then
                echo "SKIP: i386 host execution unavailable ($mode)"
                return
            fi
            cat "$sdk/run.log" >&2; exit "$rc"
        fi
    else
        "$sdk/test"
    fi
    echo "PASS: actual VM bitmap ownership lifecycle host fixture ($profile $mode)"
    if [ "$bits" = 64 ] && [ "$profile" = amd64-56 ]; then
        compile -DHOST_UBSAN -fsanitize=undefined -fno-sanitize-recover=all \
            "$vm/alloc.c" "$vm/phys_owner.c" "$vm/mmap.c" "$vm/regionavl.c" "$vm/acl.c" "$vm/dma_lease.c" "$vm/dma_lease_vm.c" "$vm/exit.c" \
            releasetools/test_vm_phys_owner.c -no-pie -Wl,--gc-sections -o "$sdk/ubsan"
        UBSAN_OPTIONS=halt_on_error=1 "$sdk/ubsan"
        echo 'PASS: actual VM physical ownership host fixture with UBSan'
    fi
}
build i386 32 legacy UP i386
build i386 32 legacy SMP i386
build amd64 64 amd64-56 UP x86_64
build amd64 64 amd64-120 UP x86_64
