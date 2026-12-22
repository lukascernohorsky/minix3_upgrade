#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
driver=minix/drivers/usb/usb2hcd
cc -std=c99 -Wall -Wextra -Werror -I"$driver" \
    "$driver/usb2.c" releasetools/test_usb2hcd.c -o "$tmp/usb2hcd"
"$tmp/usb2hcd"
cc -std=c99 -Wall -Wextra -Werror -I"$driver" \
    "$driver/usb2.c" "$driver/root_port.c" releasetools/test_usb2root.c -o "$tmp/root"
"$tmp/root"
