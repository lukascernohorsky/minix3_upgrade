#!/usr/bin/env bash
# Transfer the exact successful 4GiB primary installation between CI lanes.
# Only a producer that completed the real install may call pack. Consumers
# each receive a fresh private directory and verify both transport and disk.
set -euo pipefail

fail() { echo "UEFI primary snapshot: $*" >&2; exit 1; }
image_ok() {
    test -f "$1" && test ! -L "$1" &&
        test "$(stat -c %s "$1")" -eq 4294967296 ||
        fail "missing or wrong-size installed image"
}
image_ledger_ok() {
    test "$(wc -l < "$1")" -eq 1 &&
        grep -Eq '^[0-9a-f]{64}  target\.img$' "$1" ||
        fail "invalid image integrity ledger"
}
verify_image() {
    image_ok "$1/target.img"
    image_ledger_ok "$1/IMAGE_SHA256"
    (cd "$1" && sha256sum --check IMAGE_SHA256)
}

case "${1:-}" in
    pack)
        test "$#" -eq 3 || fail "usage: $0 pack /path/target.img /new/artifact-dir"
        image=$2
        out=$3
        test "$(basename -- "$image")" = target.img || fail "unexpected image name"
        image_ok "$image"
        mkdir -- "$out"
        out=$(CDPATH= cd -- "$out" && pwd -P)
        (
            cd -- "$(dirname -- "$image")"
            sha256sum target.img > "$out/IMAGE_SHA256"
            tar --sparse -czf "$out/snapshot.tar.gz" target.img
        )
        (cd "$out" && sha256sum snapshot.tar.gz IMAGE_SHA256 > SHA256SUMS)
        ;;
    restore)
        test "$#" -eq 3 || fail "usage: $0 restore /artifact-dir /new/consumer-dir"
        artifact=$(CDPATH= cd -- "$2" && pwd -P)
        dest=$3
        # The checksum file must name exactly the two expected artifacts;
        # never accept unexpected or duplicate records.
        test "$(wc -l < "$artifact/SHA256SUMS")" -eq 2 &&
            grep -Eq '^[0-9a-f]{64}  snapshot\.tar\.gz$' "$artifact/SHA256SUMS" &&
            grep -Eq '^[0-9a-f]{64}  IMAGE_SHA256$' "$artifact/SHA256SUMS" ||
            fail "invalid transport integrity ledger"
        (cd "$artifact" && sha256sum --check SHA256SUMS)
        image_ledger_ok "$artifact/IMAGE_SHA256"
        test "$(tar -tzf "$artifact/snapshot.tar.gz")" = target.img ||
            fail "unexpected snapshot archive inventory"
        mkdir -- "$dest"
        tar --sparse -xzf "$artifact/snapshot.tar.gz" -C "$dest"
        cp -- "$artifact/IMAGE_SHA256" "$dest/IMAGE_SHA256"
        verify_image "$dest"
        ;;
    verify)
        test "$#" -eq 2 || fail "usage: $0 verify /consumer-dir"
        verify_image "$2"
        ;;
    *) fail "usage: $0 pack|restore|verify ..." ;;
esac
