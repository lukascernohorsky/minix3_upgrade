#!/bin/sh
# Target archive/link-only allocator-free sort/search functions.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
sh releasetools/build_x86_libc_sort.sh both "$work"
