#!/bin/sh
# Host build of the actual portable L1E control-plane implementation.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
src="$root/minix/drivers/net/ale_probe"
${CC:-cc} -std=c99 -Wall -Wextra -Werror -pedantic -I "$src" \
    "$src/ale_core.c" "$src/ale_queue.c" "$root/releasetools/test_ale_probe.c" -o "$tmp/probe"
"$tmp/probe"
