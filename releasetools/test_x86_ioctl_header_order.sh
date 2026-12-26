#!/bin/sh
# Compile-only regression for the inherited public ioctl macro values.
# No target execution, device access, actual ioctl or kernel behavior.
set -eu
[ "$#" -eq 1 ] || { echo "usage: $0 STAGED_HEADERS" >&2; exit 2; }
headers=$(cd "$1" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
. "$root/releasetools/x86-ioctl-header-cases.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
x86_archive_mode
x86_archive_check_input "$headers"
for bits in 32 64; do
    x86_archive_model
    inc="$headers/ELF$bits"
    cmp "$inc/sys/ioctl.h" "$root/sys/sys/ioctl.h"
    ioctl_compile()
    {
        x86_archive_compile -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE -nostdinc \
            "-I$inc" -isystem "$builtin" -ffreestanding -fno-builtin \
            -std=gnu99 -Wall -Wextra -Werror -fsyntax-only "$1"
    }
    x86_ioctl_header_cases
    echo "PASS: ELF$bits eight inherited ioctl header orders preserve request values (strict compile-only)"
done
