#!/bin/sh
# Parser-only fixtures, never evidence of a guest executing fork.
set -eu
here=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$tmp/valid" <<'TRACE'
NATIVE: RS DIAGNOSTIC VM: native INIT region inventory verified (11 pages, 3 regions)
NATIVE: REAL INIT VM FORK REQUEST DELIVERED
NATIVE: RS DIAGNOSTIC VM: native INIT region inventory verified (11 pages, 3 regions)
NATIVE: RS DIAGNOSTIC VM: native INIT detached fork clone verified and released (11 pages)
NATIVE: REAL INIT VM FORK UNSUPPORTED REPLY
TRACE
awk -f "$here/check_init_clone.awk" "$tmp/valid" >/dev/null
for mutation in '3d' '3s/11 pages/12 pages/' '3s/3 regions/4 regions/' \
    '4s/11 pages/12 pages/' '4p' '2d' '5d' '1p' '4d'; do
    sed "$mutation" "$tmp/valid" > "$tmp/reject"
    if awk -f "$here/check_init_clone.awk" "$tmp/reject" >/dev/null 2>&1; then
        echo "accepted invalid clone trace fixture: $mutation" >&2
        exit 1
    fi
done
echo 'PASS: INIT clone trace parser unit fixtures only (1 accept, 9 reject)'
