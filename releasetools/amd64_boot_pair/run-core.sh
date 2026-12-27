#!/bin/sh
# Run from the extracted artifact. Use only a temporary virtual FAT volume.
set -eu
cd "$(dirname "$0")"
test -s EFI/BOOT/BOOTX64.EFI || { echo "Missing EFI/BOOT/BOOTX64.EFI" >&2; exit 1; }
qemu=${QEMU:-qemu-system-x86_64}
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$dir/esp/EFI/BOOT"
cp EFI/BOOT/BOOTX64.EFI "$dir/esp/EFI/BOOT/"
if [ -n "${UEFI_ROM:-}" ]; then
    set -- -bios "$UEFI_ROM"
else
    code=${OVMF_CODE:-}
    vars=${OVMF_VARS:-}
    if [ -z "$code$vars" ]; then
        for base in /usr/share/OVMF /usr/share/edk2/ovmf /usr/local/share/edk2-qemu; do
            for suffix in _4M ''; do
                if [ -r "$base/OVMF_CODE$suffix.fd" ] && [ -r "$base/OVMF_VARS$suffix.fd" ]; then
                    code="$base/OVMF_CODE$suffix.fd"
                    vars="$base/OVMF_VARS$suffix.fd"
                    break 2
                fi
            done
        done
    fi
    if [ ! -r "$code" ] || [ ! -r "$vars" ]; then
        echo "Set OVMF_CODE and OVMF_VARS, or UEFI_ROM for a combined firmware." >&2
        exit 1
    fi
    cp "$vars" "$dir/vars.fd"
    chmod u+w "$dir/vars.fd"
    set -- -drive "if=pflash,format=raw,readonly=on,file=$code" \
        -drive "if=pflash,format=raw,file=$dir/vars.fd"
fi
"$qemu" -machine q35,accel=tcg -cpu qemu64 -smp 1 -m 256 \
    -display none -monitor none -net none -no-reboot -serial mon:stdio \
    -drive "if=ide,format=raw,file=fat:rw:$dir/esp" "$@"
