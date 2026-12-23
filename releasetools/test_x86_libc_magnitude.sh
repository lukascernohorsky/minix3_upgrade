#!/bin/sh
# Target archive check in both models; ordinary host runtime smoke on amd64.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
sh releasetools/build_x86_libc_magnitude.sh both "$work"
# The object already contains the four public symbols and typed references.
# Host libc supplies process startup, not the tested implementations.
"${CC:-cc}" -m64 -std=gnu99 -Wall -Wextra -Werror -fno-builtin -no-pie \
    releasetools/x86_libc_magnitude_runtime.c \
    "$work/obj.amd64/consumer/libc-magnitude.64.rel" -o "$work/host-smoke"
"$work/host-smoke"
echo "PASS: native amd64 host integer magnitude fixtures"
