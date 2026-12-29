#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
qa=releasetools/eee1000h-offline-qa.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
expect()
{
    rc=$1; shift
    actual=0
    "${MINIX_QA_SHELL:-sh}" "$qa" "$@" > "$work/log" 2>&1 || actual=$?
    if test "$actual" -ne "$rc"; then cat "$work/log"; exit 1; fi
}
expect 3 record NOT_RUN NOT_RUN NOT_RUN NOT_RUN NOT_RUN NOT_RUN NOT_RUN
expect 3 record PASS PASS PASS NOT_RUN NOT_RUN NOT_RUN NOT_RUN
expect 0 record PASS PASS PASS PASS PASS PASS PASS
grep -F 'does not test hardware' "$work/log"
expect 1 record PASS FAIL NOT_RUN NOT_RUN NOT_RUN NOT_RUN PASS
expect 2 record PASS PASS NOT_RUN PASS NOT_RUN NOT_RUN NOT_RUN
expect 3 record PASS PASS PASS PASS PASS PASS NOT_RUN
expect 2 record NOT_RUN NOT_RUN NOT_RUN NOT_RUN NOT_RUN NOT_RUN PASS
expect 2 record PASS PASS PASS PASS PASS PASS invalid
expect 2 record PASS
img="$work/minix_x86_usb_bios.img"
manifest="$work/manifest"
printf abc > "$work/minix_x86_usb.img"
checksum()
{
    if command -v sha256sum >/dev/null 2>&1; then
        hash=$(sha256sum < "$img")
        hash=${hash%% *}
    elif command -v sha256 >/dev/null 2>&1; then
        hash=$(sha256 -q < "$img")
    else
        hash=$(shasum -a 256 < "$img")
        hash=${hash%% *}
    fi
    printf '%s  minix_x86_usb_bios.img\n' "$hash" > "$manifest"
}
write_at()
{
    # The fixture write is confined to the freshly created regular image.
    printf '%b' "$2" | dd of="$img" bs=1 seek="$1" conv=notrunc 2>/dev/null
}
fixture()
{
    dd if=/dev/zero of="$img" bs=512 count=33 2>/dev/null
    write_at 0 '\0353'
    write_at 446 '\0200'
    write_at 450 '\0201'
    write_at 454 '\0040\0000\0000\0000'
    write_at 458 '\0001\0000\0000\0000'
    write_at 510 '\0125\0252'
}
# A checksum-valid non-image is not a BIOS USB artifact.
printf abc > "$img"
checksum
expect 1 artifact "$img" "$manifest"
grep -F 'Invalid BIOS USB image MBR or partition extent' "$work/log"
fixture
checksum
expect 0 artifact "$img" "$manifest"
grep -F 'MBR and partition extent verified (not a boot test)' "$work/log"
# Recompute the manifest each time: prove the layout check itself rejects
# these cases, rather than relying on a checksum mismatch to reject them.
for case in bootcode active type start count extra signature extent; do
    fixture
    case "$case" in
        bootcode) write_at 0 '\0000';;
        active) write_at 446 '\0000';;
        type) write_at 450 '\0203';;
        start) write_at 454 '\0041';;
        count) write_at 458 '\0000';;
        extra) write_at 462 '\0200';;
        signature) write_at 511 '\0000';;
        extent) printf x >> "$img";;
    esac
    checksum
    expect 1 artifact "$img" "$manifest"
    grep -F 'Invalid BIOS USB image MBR or partition extent' "$work/log" >/dev/null
    echo "PASS: checksum-valid BIOS image with invalid $case rejected"
done
# Even a complete, valid sector is not evidence if the inspector fails.
fixture
checksum
MINIX_QA_OD=$(command -v od)
export MINIX_QA_OD
mkdir "$work/bin"
cat > "$work/bin/od" <<'WRAPPER'
#!/bin/sh
"$MINIX_QA_OD" "$@" || exit $?
: > "$MINIX_QA_MARKER"
exit 77
WRAPPER
chmod +x "$work/bin/od"
MINIX_QA_MARKER="$work/od-injected" PATH="$work/bin:$PATH" \
    expect 1 artifact "$img" "$manifest"
test -f "$work/od-injected"
echo 'PASS: real MBR inspector failure rejected after valid output'
expect 2 artifact "$work/minix_x86_usb.img" "$manifest"
echo 'PASS: operator record permits incomplete/failure states, rejects false prerequisites and malformed BIOS media'
# Enumerate all ordinary operator record statuses. Independent expected
# state rules: no passing runtime observation without login; modifier
# and replug observations depend on a working external keyboard.
count=0
for login in PASS FAIL NOT_RUN; do
for keyboard in PASS FAIL NOT_RUN; do
for modifiers in PASS FAIL NOT_RUN; do
for mouse in PASS FAIL NOT_RUN; do
for replug in PASS FAIL NOT_RUN; do
for builtin in PASS FAIL NOT_RUN; do
    tuple="$login $keyboard $modifiers $mouse $replug $builtin"
    rest="$keyboard $modifiers $mouse $replug $builtin"
    case "$tuple" in *FAIL*) expected=1;; *NOT_RUN*) expected=3;; *) expected=0;; esac
    case "$rest" in *PASS*) test "$login" = PASS || expected=2;; esac
    if test "$keyboard" != PASS; then
        case "$modifiers $replug" in *PASS*) expected=2;; esac
    fi
    expect "$expected" record-hid $tuple
    count=$((count+1))
done
done
done
done
done
done
test "$count" -eq 729
expect 2 record-hid PASS
expect 2 record-hid PASS PASS PASS PASS PASS PASS PASS
expect 2 record-hid PASS pass PASS PASS PASS PASS
expect 0 record-hid PASS PASS PASS PASS PASS PASS
grep -Fq 'does not test hardware' "$work/log"
grep -Fq 'not installation qualification' "$work/log"
echo "PASS: $count runtime HID operator status combinations and argument/label controls"
