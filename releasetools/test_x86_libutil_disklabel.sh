#!/bin/sh
# Target archive/link-only libutil metadata checksum; no disk I/O.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
sh releasetools/build_x86_libutil_disklabel.sh both "$work"
