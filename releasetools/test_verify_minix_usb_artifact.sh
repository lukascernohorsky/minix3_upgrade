#!/bin/sh
# CPU-only synthetic sector fixtures; never open a block device.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
img="$work/minix_x86_usb.img"
manifest="$work/SHA256SUMS.raw"
verify=releasetools/verify_minix_usb_artifact.sh
checksum()
{
    if command -v sha256sum >/dev/null 2>&1; then
        hash=$(sha256sum < "$img"); hash=${hash%% *}
    elif command -v sha256 >/dev/null 2>&1; then
        hash=$(sha256 -q < "$img")
    else
        hash=$(shasum -a 256 < "$img"); hash=${hash%% *}
    fi
    printf '%s  minix_x86_usb.img\n' "$hash" > "$manifest"
}
write_at()
{
    printf '%b' "$2" | dd of="$img" bs=1 seek="$1" conv=notrunc 2>/dev/null
}
fixture()
{
    # Synthetic one-sector ESP: proof of expected field handling only.
    dd if=/dev/zero of="$img" bs=512 count=2049 2>/dev/null
    write_at 450 '\0357'
    write_at 454 '\0000\0010\0000\0000'
    write_at 458 '\0001\0000\0000\0000'
    write_at 510 '\0125\0252'
    write_at $((1048576+11)) '\0000\0002'
    write_at $((1048576+28)) '\0000\0010\0000\0000'
    write_at $((1048576+82)) 'FAT32   '
    write_at $((1048576+510)) '\0125\0252'
}
expect()
{
    rc=$1; shift
    actual=0
    sh "$verify" "$@" > "$work/log" 2>&1 || actual=$?
    if [ "$actual" -ne "$rc" ]; then cat "$work/log"; exit 1; fi
}
# Old checksum-only verifier accepted arbitrary matching data.
printf abc > "$img"
checksum
sh releasetools/verify_minix_artifact.sh "$img" "$manifest" >/dev/null
expect 1 "$img" "$manifest"
grep -F 'Invalid UEFI USB image MBR or ESP extent' "$work/log" >/dev/null
fixture
checksum
expect 0 "$img" "$manifest"
grep -F 'ESP extent and FAT32 boot sector verified (not a boot test)' "$work/log"
for case in bootcode active type start count extra mbrsig extent bps hidden label fatsig; do
    fixture
    case "$case" in
        bootcode) write_at 0 '\0353';;
        active) write_at 446 '\0200';;
        type) write_at 450 '\0201';;
        start) write_at 454 '\0001';;
        count) write_at 458 '\0000';;
        extra) write_at 462 '\0200';;
        mbrsig) write_at 511 '\0000';;
        extent) printf x >> "$img";;
        bps) write_at $((1048576+12)) '\0004';;
        hidden) write_at $((1048576+28)) '\0001';;
        label) write_at $((1048576+82)) 'FAT16   ';;
        fatsig) write_at $((1048576+511)) '\0000';;
    esac
    checksum
    expect 1 "$img" "$manifest"
    grep -F 'SHA-256 verified' "$work/log" >/dev/null
    grep -E 'Invalid UEFI USB (image MBR or ESP extent|FAT32 boot sector)' "$work/log" >/dev/null
    echo "PASS: checksum-valid UEFI image with invalid $case rejected"
done
fixture
checksum
write_at 0 '\0353'
expect 1 "$img" "$manifest"
grep -F 'SHA-256 mismatch' "$work/log" >/dev/null
# A successful inspector report must not conceal a failed command.
fixture
checksum
MINIX_QA_OD=$(command -v od)
export MINIX_QA_OD
mkdir "$work/bin"
cat > "$work/bin/od" <<'WRAPPER'
#!/bin/sh
"$MINIX_QA_OD" "$@" || exit $?
case "$*" in
    *' -j 1048576 '*) : > "$MINIX_QA_MARKER"; exit 77 ;;
esac
WRAPPER
chmod +x "$work/bin/od"
MINIX_QA_MARKER="$work/od-injected" PATH="$work/bin:$PATH" \
    expect 1 "$img" "$manifest"
test -f "$work/od-injected"
echo 'PASS: real FAT32 inspector failure rejected after valid output'
cp "$img" "$work/minix_x86.iso"
expect 2 "$work/minix_x86.iso" "$manifest"
echo 'PASS: USB-only verifier enforces released image profiles'
