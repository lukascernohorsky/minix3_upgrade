#!/bin/sh
set -eu
[ "$#" -eq 1 ] || exit 2
inc=$(cd "$1/ELF64" && pwd -P)
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' 0
trap 'exit 1' HUP INT TERM
cc=${CC:-cc}
builtin=$("$cc" -print-file-name=include)
for file in bin/ps/minix_live_kvm.c releasetools/test_amd64_ps_live.c; do
    "$cc" -m64 -D__minix -D__NetBSD__ -D_MINIX -D_NETBSD_SOURCE \
        -ffreestanding -fno-builtin -fno-pie -fno-stack-protector \
        -nostdinc -I"$inc" -isystem "$builtin" -std=gnu99 \
        -Wall -Wextra -Werror -O2 -c "$file" -o "$work/$(basename "$file" .c).o"
done
"$cc" -m64 -no-pie "$work/minix_live_kvm.o" "$work/test_amd64_ps_live.o" -o "$work/test"
"$work/test"
