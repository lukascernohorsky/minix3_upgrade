#!/bin/sh
# Host model only: compile the actual printroot source with benign stat
# and directory fixtures. No target execution or real block-device access.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$work/include/minix"
# Use the actual declarations/constants required by printroot, rather
# than importing target-specific mount and CPU types into the host test.
sed -n '/^int fsversion(/p; /^#define FSVERSION_/p' \
    minix/include/minix/minlib.h > "$work/include/minix/minlib.h"
cc -std=c17 -D_DEFAULT_SOURCE -Wall -Wextra -Werror \
    -I"$work/include" -I"$root/minix/commands/printroot" \
    releasetools/test_amd64_printroot.c -o "$work/printroot"
test "$(PRINTROOT_CASE=match "$work/printroot" -r)" = /dev/imgrd
for scenario in missing root-error dir-error; do
    set +e
    PRINTROOT_CASE=$scenario "$work/printroot" -r > "$work/out"
    status=$?
    set -e
    test "$status" -eq 1
    test "$(cat "$work/out")" = /dev/unknown
done
echo 'PASS: actual printroot -r host inventory model (matching block, missing block, root and directory errors)'
