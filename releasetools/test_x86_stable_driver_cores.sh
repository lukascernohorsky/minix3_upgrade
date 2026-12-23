#!/bin/sh
# Compile the portable imported driver cores using the actual target
# headers for each x86 data model. This does not start a device or
# qualify DMA, IPC, a full target build, or hardware operation.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
sh releasetools/build_x86_driver_cores.sh both "$work"
