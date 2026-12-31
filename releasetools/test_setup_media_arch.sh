#!/bin/sh
# Exercise the real architecture path and temporary AMD64 BIOS admission gate in
# an inert shell fixture. No commands that access a target disk are run.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
src=minix/commands/setup/setup.sh
sed -n '/^setup_media_arch()/,/^)/p' "$src" > "$work/arch"
sed -n '/^setup_arch=\$(setup_media_arch)/,/^uefi_esp_blocks=/p' "$src" >> "$work/arch"
sed -n '/^sets=\//p' "$src" >> "$work/arch"
test "$(grep -c '^sets=' "$work/arch")" = 1
uname() {
    [ "$#" = 1 ] && [ "$1" = -m ] || return 2
    printf '%s\n' "$fixture_arch"
    return "${fixture_status:-0}"
}
run()
(
    fixture_arch=$1; uefi_mode=$2; fixture_status=${3:-0}
    . "$work/arch"
    printf '%s %s\n' "$sets" "$uefi_payload"
)
test "$(run i386 '')" = '/i386/binary/sets /i386/binary/uefi-esp.img'
for mode in E U G; do
    test "$(run i386 "$mode")" = '/i386/binary/sets /i386/binary/uefi-esp.img'
    test "$(run amd64 "$mode")" = '/amd64/binary/sets /amd64/binary/uefi-esp.img'
done
if run amd64 '' > "$work/out" 2>&1; then exit 1; fi
grep -q 'AMD64 BIOS installation is not yet qualified' "$work/out"
for arch in x86_64 aarch64 arm '' '../i386' 'i386/amd64' 'amd64 extra'; do
    if run "$arch" E > "$work/out" 2>&1; then exit 1; fi
    grep -q 'Unsupported MINIX' "$work/out"
done
if run amd64 E 1 > "$work/out" 2>&1; then exit 1; fi
# A valid-looking environment variable must not change the actual architecture.
setup_arch=amd64
test "$(run i386 E)" = '/i386/binary/sets /i386/binary/uefi-esp.img'
printf '%s\n' 'PASS: installer selects native media and rejects the not-yet-qualified AMD64 BIOS path'
