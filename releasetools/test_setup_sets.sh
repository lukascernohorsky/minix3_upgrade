#!/bin/sh
# Exercise production helpers and both early exits without accessing disks.
set -eu
src=minix/commands/setup/setup.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sed -n '/^check_set_checksums()/,/^)/p; /^check_sets()/,/^)/p; /^extract_sets()/,/^)/p' "$src" > "$work/helpers"
. "$work/helpers"
dir=$work/sets
target=$work/target
mkdir "$dir" "$target"
echo untouched > "$target/marker"
reject()
{
    if check_sets "$dir"; then echo "accepted invalid media" >&2; exit 1; fi
    test "$(cat "$target/marker")" = untouched
}
# Host fixture for the actual native cksum -a sha512 -q file interface.
# Use real SHA512 bytes, not a canned success; a late producer error is
# deliberately injected after the correct digest has already been printed.
cksum()
{
    [ "$#" = 4 ] && [ "$1" = -a ] && [ "$2" = sha512 ] &&
        [ "$3" = -q ] || return 2
    python3 - "$4" <<'PYCKSUM' || return 1
import hashlib
import pathlib
import sys
print(hashlib.sha512(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest())
PYCKSUM
    [ "${checksum_mode:-normal}" = normal ]
}
refresh_manifest()
(
    cd "$dir" || exit 1
    python3 - <<'PYMANIFEST'
import hashlib
import pathlib
with open("SHA512", "w") as out:
    for path in sorted(pathlib.Path(".").glob("*.tgz")):
        print(f"SHA512 ({path.name}) = {hashlib.sha512(path.read_bytes()).hexdigest()}",
              file=out)
PYMANIFEST
)
pax()
{
    case "$1" in
        -O)
            test "$#" -eq 3 && test "$2" = -E && test "$3" = 0 || return 2
            case ${listing_mode:-normal} in
                partial-error) printf '%s\n' partial; return 3 ;;
                empty) return 0 ;;
                early-success) printf '%s\n' partial; return 0 ;;
                normal) tar -tf - ;;
                *) return 2 ;;
            esac
            ;;
        -Orz)
            echo "$3" >> "$work/calls"
            return "${failure:-0}"
            ;;
        *) return 2 ;;
    esac
}
reject
mkdir "$work/archive"
for name in minix-base minix-kernel; do
    echo "$name" > "$work/archive/$name"
    tar -czf "$dir/$name.tgz" -C "$work/archive" "$name"
    echo '    1' > "$dir/$name.count"
    echo 1025 > "$dir/$name.size"
done
# This was accepted by the old helper: all archives are readable and have
# valid metadata, but the manifest is absent.
reject
refresh_manifest
test "$(check_sets "$dir")" = 3
cp "$dir/SHA512" "$work/manifest"
: > "$dir/SHA512"
reject
head -n 1 "$work/manifest" > "$dir/SHA512"
reject
cp "$work/manifest" "$dir/SHA512"
head -n 1 "$work/manifest" >> "$dir/SHA512"
reject
sed '1s/SHA512 /MD5 /' "$work/manifest" > "$dir/SHA512"
reject
sed '1s/ = .*$/ = 1234/' "$work/manifest" > "$dir/SHA512"
reject
sed '1s/ (minix/ (..\/minix/' "$work/manifest" > "$dir/SHA512"
reject
sed '1s/minix-base.tgz/unknown.tgz/' "$work/manifest" > "$dir/SHA512"
reject
sed '1s/$/ /' "$work/manifest" > "$dir/SHA512"
reject
sed '1s/ = .*$/ = 00000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000/' "$work/manifest" > "$dir/SHA512"
reject
cp "$work/manifest" "$dir/SHA512"
checksum_mode=late-error
reject
checksum_mode=normal
# A different but well-formed gzip/tar, with the old size metadata and
# original manifest, must be rejected before the first destructive action.
cp "$dir/minix-base.tgz" "$work/original-base.tgz"
echo 'different but valid content' > "$work/archive/minix-base"
tar -czf "$dir/minix-base.tgz" -C "$work/archive" minix-base
reject
cp "$work/original-base.tgz" "$dir/minix-base.tgz"
cp "$dir/minix-base.tgz" "$dir/minix-extra.tgz"
echo 1 > "$dir/minix-extra.count"
echo 1025 > "$dir/minix-extra.size"
reject
rm "$dir/minix-extra.tgz" "$dir/minix-extra.count" "$dir/minix-extra.size"
test "$(check_sets "$dir")" = 3
# An optical RAM root can have less free space than the pathname listing.
# Cap regular file output at 1 KiB (pipes are not subject to this limit).
# The old implementation writes the full listing to /tmp and fails here.
cp "$dir/minix-base.tgz" "$work/base.tgz"
mkdir "$work/large"
i=0
while [ "$i" -lt 100 ]; do
    touch "$work/large/file-with-a-long-name-for-the-optical-ram-root-$i"
    i=$((i + 1))
done
tar -czf "$dir/minix-base.tgz" -C "$work/large" .
refresh_manifest
test "$(tar -tzf "$dir/minix-base.tgz" | wc -c)" -gt 1024
(
    trap '' XFSZ
    ulimit -f 1
    test "$(check_sets "$dir" 2>/dev/null)" = 3
)
cp "$work/base.tgz" "$dir/minix-base.tgz"
refresh_manifest
# A successful consumer must not mask a failed producer, even after it
# has emitted a plausible listing, and an empty listing remains invalid.
listing_mode=partial-error
reject
listing_mode=empty
reject
listing_mode=normal
test "$(check_sets "$dir")" = 3
# A valid tar listing can end before gzip checks its CRC. Even a consumer
# that exits successfully without reading the stream must not hide a
# corrupt gzip trailer (with a matching SHA512 manifest).
cp "$dir/minix-base.tgz" "$work/trailer-original.tgz"
python3 - "$dir/minix-base.tgz" <<'PYCRC'
from pathlib import Path
import sys
p = Path(sys.argv[1])
b = bytearray(p.read_bytes())
b[-8] ^= 1
p.write_bytes(b)
PYCRC
refresh_manifest
listing_mode=early-success
reject
listing_mode=normal
reject
cp "$work/trailer-original.tgz" "$dir/minix-base.tgz"
refresh_manifest
test "$(check_sets "$dir")" = 3
rm "$dir/minix-base.count"
reject
echo 1 > "$dir/minix-base.count"
echo bad > "$dir/minix-kernel.size"
reject
echo 1025 > "$dir/minix-kernel.size"
mv "$dir/minix-base.tgz" "$work/saved"
reject
echo broken > "$dir/minix-base.tgz"
refresh_manifest
reject
mv "$work/saved" "$dir/minix-base.tgz"
refresh_manifest
failure=9
if extract_sets "$dir" "$target"; then exit 1; fi
test "$(wc -l < "$work/calls")" -eq 1
failure=0
if extract_sets "$dir" "$target"; then exit 1; fi
mkdir -p "$target/dev" "$target/etc" "$target/bin" "$target/boot/minix/.temp"
echo test > "$target/boot/minix/.temp/kernel"
touch "$target/bin/sh"
chmod +x "$target/bin/sh"
extract_sets "$dir" "$target"
# Stop the script at the first possible interactive stage even if it regresses.
sed -e "s|^setup_arch=.*|setup_arch=i386|" -e "s|^sets=.*|sets=$work/missing|" -e '/^# \/etc\/mtab is a compatibility/,$d' "$src" > "$work/setup"
echo 'exit 77' >> "$work/setup"
rc=0
USER=root sh "$work/setup" </dev/null > "$work/out" 2>&1 || rc=$?
test "$rc" = 1
grep -q 'Setup aborted before disk selection' "$work/out"
# Simulate losing a set after initial validation. Never execute disk tools.
sed -n '/^# UEFI upgrade may have waited/,/^fi$/p' "$src" > "$work/preformat"
test -s "$work/preformat"
preformat()
(
    uefi_mode=U
    uefi_gpt=no
    esp=$work/esp
    uefi_backup=$work/backup
    uefi_mbr_reinstall_ready() { [ "${fixture_mbr_ready:-yes}" = yes ]; }
    uefi_readback() { [ "${fixture_esp_ready:-yes}" = yes ]; }
    sets=$dir
    USRKB=3
    . "$work/preformat"
)
preformat
if fixture_mbr_ready=no preformat; then exit 1; fi
if fixture_esp_ready=no preformat; then exit 1; fi
mv "$dir/minix-base.count" "$work/count"
if preformat; then exit 1; fi
mv "$work/count" "$dir/minix-base.count"
echo 4096 > "$dir/minix-base.size"
if preformat; then exit 1; fi
echo 1025 > "$dir/minix-base.size"
cp "$dir/minix-kernel.tgz" "$work/kernel.tgz"
printf '%s\n' 'valid gzip, not a tar archive' | gzip > "$dir/minix-kernel.tgz"
gzip -t "$dir/minix-kernel.tgz"
refresh_manifest
reject
if preformat; then exit 1; fi
cp "$work/kernel.tgz" "$dir/minix-kernel.tgz"
refresh_manifest
preformat
test "$(cat "$target/marker")" = untouched
echo 'Setup archive fixtures passed'

# Explicit unsafe targets must be rejected before the full optical scan.
sed -n '/^uefi_preflight_target()/,/^)/p' "$src" > "$work/preflight"
. "$work/preflight"
uefi_disk="$work/target"
uefi_mode=E
devsize() { echo "${fixture_size:-8192}"; }
uefi_disk_is_unmounted() { [ "${fixture_mounted:-no}" = no ]; }
uefi_disk_is_empty() { [ "${fixture_blank:-yes}" = yes ] && [ -s "$uefi_zero" ]; }
uefi_preflight_target
if fixture_mounted=yes uefi_preflight_target; then exit 1; fi
if fixture_blank=no uefi_preflight_target; then exit 1; fi
if fixture_size=invalid uefi_preflight_target; then exit 1; fi
if fixture_size=100 uefi_preflight_target; then exit 1; fi
uefi_mode=U
fixture_blank=no uefi_preflight_target
python3 - "$src" <<'PY'
import sys
from pathlib import Path
s=Path(sys.argv[1]).read_text()
assert s.index("uefi_preflight_target || exit 1") < s.index('USRKB=$(check_sets')
PY

# Final unmount is bounded, device-specific and never forced. Non-busy
# failures must stop immediately; no ESP write is allowed after failure.
sed -n '/^setup_unmount_target()/,/^)/p' "$src" > "$work/unmount-helper"
. "$work/unmount-helper"
UMOUNT_CALLS="$work/unmount-calls"
umount() {
    [ "$#" = 1 ] && [ "$1" = /dev/c0d0p0s2 ] || exit 2
    echo "$1" >> "$UMOUNT_CALLS"
    calls=$(wc -l < "$UMOUNT_CALLS")
    case "$fixture_umount" in
        busy-once) [ "$calls" -gt 1 ] && return 0 ;;
        busy) ;;
        error) echo 'umount: I/O error' >&2; return 1 ;;
    esac
    echo 'umount: Device busy' >&2
    return 1
}
sync() { :; }
sleep() { :; }
mount() { :; }
: > "$UMOUNT_CALLS"
fixture_umount=busy-once setup_unmount_target /dev/c0d0p0s2
test "$(wc -l < "$UMOUNT_CALLS")" -eq 2
: > "$UMOUNT_CALLS"
if fixture_umount=busy setup_unmount_target /dev/c0d0p0s2; then exit 1; fi
test "$(wc -l < "$UMOUNT_CALLS")" -eq 5
: > "$UMOUNT_CALLS"
if fixture_umount=error setup_unmount_target /dev/c0d0p0s2; then exit 1; fi
test "$(wc -l < "$UMOUNT_CALLS")" -eq 1
