#!/bin/sh
# Use actual production source with only the required harmless path header.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$work/include/minix"
cp minix/include/minix/paths.h "$work/include/minix/"
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror -I"$work/include" \
    -Iminix/commands/ramdisk releasetools/test_amd64_ramdisk_size.c \
    -o "$work/check"
"$work/check"
