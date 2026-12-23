#!/bin/sh
# Target archive/link-only string/radix64 functions; no runtime.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
sh releasetools/build_x86_libc_strings.sh both "$work"
