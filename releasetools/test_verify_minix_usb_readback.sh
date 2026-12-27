#!/bin/sh
# All source and readback images are disposable regular fixture files.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
verify=releasetools/verify_minix_usb_readback.sh
manifest="$work/SHA256SUMS.raw"
image="$work/minix_x86_usb_bios.img"
readback="$work/readback.raw"
write_at()
{
    printf '%b' "$2" | dd of="$image" bs=1 seek="$1" conv=notrunc 2>/dev/null
}
checksum()
{
    if command -v sha256sum >/dev/null 2>&1; then
        hash=$(sha256sum < "$image"); hash=${hash%% *}
    elif command -v sha256 >/dev/null 2>&1; then
        hash=$(sha256 -q < "$image")
    else
        hash=$(shasum -a 256 < "$image"); hash=${hash%% *}
    fi
    printf '%s  %s\n' "$hash" "${image##*/}" > "$manifest"
}
# Exact BIOS MBR fixture layout as specified by x86_usbimage.sh.
dd if=/dev/zero of="$image" bs=512 count=33 2>/dev/null
write_at 0 '\0353'
write_at 446 '\0200'
write_at 450 '\0201'
write_at 454 '\0040'
write_at 458 '\0001'
write_at 510 '\0125\0252'
checksum
expect()
{
    wanted=$1; shift
    rc=0
    sh "$verify" "$@" > "$work/log" 2>&1 || rc=$?
    if [ "$rc" -ne "$wanted" ]; then cat "$work/log" >&2; exit 1; fi
}
cp "$image" "$readback"
expect 0 "$image" "$manifest" "$readback"
grep -F 'captured readback matches all 16896 image bytes' "$work/log"
printf 'trailing device capacity' >> "$readback"
expect 0 "$image" "$manifest" "$readback"
grep -F 'trailing bytes ignored' "$work/log"
# First, middle and last byte of the image prefix must all be compared.
for offset in 0 8448 16895; do
    cp "$image" "$readback"
    printf '\377' | dd of="$readback" bs=1 seek="$offset" conv=notrunc 2>/dev/null
    expect 1 "$image" "$manifest" "$readback"
    echo "PASS: mismatch at image byte $offset rejected"
done
head -c 16895 "$image" > "$readback"
expect 1 "$image" "$manifest" "$readback"
echo 'PASS: one-byte-short readback rejected'
expect 2 "$image" "$manifest" "$image"
ln "$image" "$work/alias.raw"
expect 2 "$image" "$manifest" "$work/alias.raw"
expect 2 "$image" "$manifest" "$work"
echo 'PASS: source path, hard link and directory rejected as readback'
# Even a perfect copy must fail if the source manifest is wrong.
cp "$image" "$readback"
printf '%064d  %s\n' 0 "${image##*/}" > "$manifest"
expect 1 "$image" "$manifest" "$readback"
grep -F 'SHA-256 mismatch' "$work/log"
checksum
# Exercise actual reader output followed by a late nonzero status.
MINIX_QA_HEAD=$(command -v head)
export MINIX_QA_HEAD
mkdir "$work/bin"
cat > "$work/bin/head" <<'WRAPPER'
#!/bin/sh
"$MINIX_QA_HEAD" "$@" || exit $?
: > "$MINIX_QA_MARKER"
exit 77
WRAPPER
chmod +x "$work/bin/head"
MINIX_QA_MARKER="$work/head-injected" PATH="$work/bin:$PATH" \
    expect 1 "$image" "$manifest" "$readback"
test -f "$work/head-injected"
grep -F 'USB readback reader failed' "$work/log"
echo 'PASS: real readback stream failure rejected after complete valid bytes'
# The unified UEFI profile must also work with the same readback entrypoint.
image="$work/minix_x86_usb.img"
dd if=/dev/zero of="$image" bs=512 count=2049 2>/dev/null
write_at 450 '\0357'
write_at 454 '\0000\0010'
write_at 458 '\0001'
write_at 510 '\0125\0252'
write_at $((1048576+11)) '\0000\0002'
write_at $((1048576+28)) '\0000\0010'
write_at $((1048576+82)) 'FAT32   '
write_at $((1048576+510)) '\0125\0252'
checksum
cp "$image" "$readback"
printf 'trailing' >> "$readback"
expect 0 "$image" "$manifest" "$readback"
grep -F 'UEFI USB MBR, ESP extent and FAT32 boot sector verified' "$work/log"
grep -F 'captured readback matches all 1049088 image bytes' "$work/log"
