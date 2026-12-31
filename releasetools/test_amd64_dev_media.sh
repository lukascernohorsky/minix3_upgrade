#!/bin/sh
# Real firmware boot of DEVELOPMENT media into its real RAM-root login.
# No writable SATA target, no installer, no persistent-write claim.
set -eu
case "$#" in
    1)
        usb=0; iso=0
        sh "$0" "$1" USB || usb=$?
        sh "$0" "$1" ISO || iso=$?
        printf "Independent USB and ISO runtime status: %s %s\n" "$usb" "$iso"
        test "$usb" = 0; test "$iso" = 0
        echo "Both real development media booted; no installation, authentication or SATA persistence claimed"
        exit 0;;
    2) case "$2" in USB|ISO) ;; *) exit 2;; esac;;
    *) echo "usage: $0 DEVELOPMENT-MEDIA-DIR [USB|ISO]" >&2; exit 2;;
esac
media=$(cd "$1" && pwd -P)
for name in minix-amd64-dev-ram-usb.img minix-amd64-dev-ram.iso; do
    test -f "$media/$name"; test ! -L "$media/$name"
done
test "$(wc -l < "$media/IMAGE-SHA256SUMS")" -eq 2
(cd "$media" && sha256sum -c IMAGE-SHA256SUMS)
code=${OVMF_DIR:-/usr/share/OVMF}/OVMF_CODE_4M.fd
vars=${OVMF_DIR:-/usr/share/OVMF}/OVMF_VARS_4M.fd
test -r "$code"; test -r "$vars"
command -v qemu-system-x86_64 >/dev/null
work=$(mktemp -d)
pid=
cleanup() {
    if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
boot() {
    kind=$1; shift
    cp "$vars" "$work/$kind-vars.fd"
    qemu-system-x86_64 -machine q35,accel=tcg -cpu qemu64 -m 512 -smp 1 \
        -no-reboot -display none -net none -monitor none \
        -serial "file:$work/$kind.log" -serial "file:$work/$kind-console.log" -serial null \
        -drive "if=pflash,format=raw,readonly=on,file=$code" \
        -drive "if=pflash,format=raw,file=$work/$kind-vars.fd" \
        "$@" > "$work/$kind-qemu.log" 2>&1 &
    pid=$!
    for sec in $(seq 1 180); do
        if grep -Fq 'Minix/amd64 ' "$work/$kind-console.log" 2>/dev/null &&
            grep -Eq '^login:' "$work/$kind-console.log" 2>/dev/null; then break; fi
        if ! kill -0 "$pid" 2>/dev/null ||
            grep -Eq 'NATIVE: PANIC|NATIVE: CPU EXCEPTION|NATIVE: MODULE REJECTED' "$work/$kind.log" 2>/dev/null; then break; fi
        sleep 1
    done
    kill "$pid" 2>/dev/null || :; wait "$pid" 2>/dev/null || :; pid=
    cat "$work/$kind-qemu.log"
    test -f "$work/$kind.log"
    tr -d '\r' < "$work/$kind.log" > "$work/$kind-text"
    cat "$work/$kind-text"
    test -f "$work/$kind-console.log"
    cat "$work/$kind-console.log"
    grep -Fxq 'NATIVE: ESP MODULES LOADED' "$work/$kind-text"
    grep -Fq 'Minix/amd64 ' "$work/$kind-console.log"
    grep -Eq '^login:' "$work/$kind-console.log"
    if grep -Eq 'NATIVE: PANIC|NATIVE: CPU EXCEPTION|NATIVE: MODULE REJECTED' "$work/$kind-text"; then return 1; fi
    echo "PASS: OVMF $kind actual development medium reached real AMD64 RAM-root login prompt"
}
case "$2" in
USB) boot USB -device qemu-xhci,id=xhci \
    -drive "if=none,id=usbmedia,format=raw,readonly=on,file=$media/minix-amd64-dev-ram-usb.img" \
    -device usb-storage,bus=xhci.0,drive=usbmedia,bootindex=1;;
ISO) boot ISO -drive "if=ide,media=cdrom,format=raw,readonly=on,file=$media/minix-amd64-dev-ram.iso";;
esac
