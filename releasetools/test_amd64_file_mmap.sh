#!/bin/sh
# Host contract sanity only. Native execution of the same source is a
# separate required milestone; host success does not qualify MINIX VM.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cd "$work"
for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
    "${CC:-cc}" -std=gnu99 -Wall -Wextra -Werror -O2 $flags \
        "$root/releasetools/test_amd64_file_mmap.c" -o file-mmap
    ./file-mmap
    test -z "$(find . -maxdepth 1 -name '.file-mmap-*' -print)"
done
echo 'PASS: host ordinary file mmap contract sanity (not native MINIX qualification)'
