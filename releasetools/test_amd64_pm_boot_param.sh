#!/bin/sh
set -eu
test "$#" -eq 1
headers=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
x86_archive_mode
test "$native_archive" = no
bits=64; x86_archive_model
pm=minix/servers/pm
compile()
{
    x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -D_SYSTEM=1 \
        -nostdinc -I"$headers/ELF64" -isystem "$builtin" -Iminix -Ilib/libc/include -I"$pm" \
        -Iminix/kernel/arch/x86_64/include -fno-builtin -fno-pie -fno-pic -fno-stack-protector \
        -ffunction-sections -fdata-sections -std=gnu99 -Werror -O2 "$@"
}
compile -c "$pm/misc.c" -o "$work/misc.o"
compile -c "$pm/utility.c" -o "$work/utility.o"
compile -c releasetools/test_amd64_pm_boot_param.c -o "$work/model.o"
"${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/misc.o" "$work/utility.o" "$work/model.o" -o "$work/model"
"$work/model"
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror -Iminix/kernel/arch/x86_64/include \
    releasetools/test_amd64_pm_param_scope.c -o "$work/scope"
"$work/scope"
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror -Iminix/kernel/arch/x86_64/include \
    releasetools/test_amd64_pm_runctl.c -o "$work/runctl"
"$work/runctl"
compile -D__kernel__ -c minix/kernel/system/do_runctl.c -o "$work/common-runctl.o"
compile -D__kernel__ -c releasetools/test_amd64_pm_runctl_model.c -o "$work/runctl-model.o"
"${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/common-runctl.o" "$work/runctl-model.o" -o "$work/common-runctl"
"$work/common-runctl"
compile -c releasetools/test_amd64_tty_ioctl_scope.c -o "$work/tty-ioctl-scope.o"
"${CC:-cc}" -m64 -no-pie "$work/tty-ioctl-scope.o" -o "$work/tty-ioctl-scope"
"$work/tty-ioctl-scope"
compile -Iminix/servers/vfs -c minix/servers/vfs/device.c -o "$work/vfs-device.o"
compile -Iminix/servers/vfs -c releasetools/test_amd64_tty_vfs_grant.c -o "$work/tty-grant-model.o"
"${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/vfs-device.o" "$work/tty-grant-model.o" -o "$work/tty-grant-model"
"$work/tty-grant-model"
compile -D__kernel__ -c minix/kernel/system/do_settime.c -o "$work/settime.o"
compile -D__kernel__ -c minix/kernel/system/do_stime.c -o "$work/stime.o"
compile -D__kernel__ -c releasetools/test_amd64_common_settime.c -o "$work/clock-model.o"
"${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/settime.o" "$work/stime.o" "$work/clock-model.o" -o "$work/clock-model"
"$work/clock-model"
