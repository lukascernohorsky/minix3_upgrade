#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
driver=minix/drivers/usb/usb2hcd
# Use the same entry point for optional fail-fast UBSan validation.
case "${USB2_UBSAN:-0}" in
    0|1) ;;
    *) echo "USB2_UBSAN must be 0 or 1" >&2; exit 1 ;;
esac
compile()
{
    if [ "${USB2_UBSAN:-0}" = 1 ]; then
        "${CC:-cc}" -fsanitize=undefined -fno-sanitize-recover=all "$@"
    else
        "${CC:-cc}" "$@"
    fi
}
compile -std=c99 -Wall -Wextra -Werror -I"$driver" \
    "$driver/usb2.c" releasetools/test_usb2hcd.c -o "$tmp/usb2hcd"
"$tmp/usb2hcd"
compile -std=c99 -Wall -Wextra -Werror -I"$driver" \
    "$driver/usb2.c" "$driver/root_port.c" releasetools/test_usb2root.c -o "$tmp/root"
"$tmp/root"
compile -std=c99 -Wall -Wextra -Werror -I"$driver" \
    "$driver/usb2.c" "$driver/ehci_control.c" "$driver/device_descriptor.c" \
    releasetools/test_usb2ehci_control.c -o "$tmp/ehci-control"
"$tmp/ehci-control"
compile -std=c99 -Wall -Wextra -Werror -I"$driver" \
    "$driver/device_descriptor.c" releasetools/test_usb2device_descriptor.c \
    -o "$tmp/device-descriptor"
"$tmp/device-descriptor"
compile -std=c99 -Wall -Wextra -Werror -I"$driver" \
    "$driver/configuration_descriptor.c" releasetools/test_usb2configuration.c \
    -o "$tmp/configuration-descriptor"
"$tmp/configuration-descriptor"
compile -std=c99 -Wall -Wextra -Werror -I"$driver" \
    "$driver/configuration_descriptor.c" "$driver/hid_boot.c" \
    releasetools/test_usb2hid_boot.c -o "$tmp/hid-boot"
"$tmp/hid-boot"
compile -std=c99 -Wall -Wextra -Werror -I"$driver" \
    "$driver/configuration_descriptor.c" "$driver/mass_storage.c" \
    releasetools/test_usb2mass_storage.c -o "$tmp/mass-storage"
"$tmp/mass-storage"
compile -std=c99 -Wall -Wextra -Werror -I"$driver" \
    "$driver/hub_metadata.c" "$driver/device_descriptor.c" \
    "$driver/configuration_descriptor.c" releasetools/test_usb2hub_metadata.c \
    -o "$tmp/hub-metadata"
"$tmp/hub-metadata"
compile -std=c99 -Wall -Wextra -Werror -I"$driver" \
    "$driver/string_descriptor.c" releasetools/test_usb2string.c \
    -o "$tmp/string-descriptor"
"$tmp/string-descriptor"
compile -std=c99 -Wall -Wextra -Werror -I"$driver" \
    "$driver/cdc_line_coding.c" releasetools/test_usb2cdc_line_coding.c \
    -o "$tmp/cdc-line-coding"
"$tmp/cdc-line-coding"
compile -std=c99 -Wall -Wextra -Werror -I"$driver" \
    "$driver/cdc_serial_state.c" releasetools/test_usb2cdc_serial_state.c \
    -o "$tmp/cdc-serial-state"
"$tmp/cdc-serial-state"
compile -std=c99 -Wall -Wextra -Werror -I"$driver" \
    "$driver/cdc_network_state.c" releasetools/test_usb2cdc_network_state.c \
    -o "$tmp/cdc-network-state"
"$tmp/cdc-network-state"
