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
cc -std=c99 -Wall -Wextra -Werror -I"$driver" \
    "$driver/usb2.c" "$driver/ehci_control.c" "$driver/device_descriptor.c" \
    releasetools/test_usb2ehci_control.c -o "$tmp/ehci-control"
"$tmp/ehci-control"
cc -std=c99 -Wall -Wextra -Werror -I"$driver" \
    "$driver/device_descriptor.c" releasetools/test_usb2device_descriptor.c \
    -o "$tmp/device-descriptor"
"$tmp/device-descriptor"
cc -std=c99 -Wall -Wextra -Werror -I"$driver" \
    "$driver/configuration_descriptor.c" releasetools/test_usb2configuration.c \
    -o "$tmp/configuration-descriptor"
"$tmp/configuration-descriptor"
cc -std=c99 -Wall -Wextra -Werror -I"$driver" \
    "$driver/configuration_descriptor.c" "$driver/hid_boot.c" \
    releasetools/test_usb2hid_boot.c -o "$tmp/hid-boot"
"$tmp/hid-boot"
cc -std=c99 -Wall -Wextra -Werror -I"$driver" \
    "$driver/configuration_descriptor.c" "$driver/mass_storage.c" \
    releasetools/test_usb2mass_storage.c -o "$tmp/mass-storage"
"$tmp/mass-storage"
cc -std=c99 -Wall -Wextra -Werror -I"$driver" \
    "$driver/hub_metadata.c" "$driver/device_descriptor.c" \
    "$driver/configuration_descriptor.c" releasetools/test_usb2hub_metadata.c \
    -o "$tmp/hub-metadata"
"$tmp/hub-metadata"
