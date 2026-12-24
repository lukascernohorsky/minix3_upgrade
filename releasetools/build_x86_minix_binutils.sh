#!/bin/sh
# Experimental host-built cross binutils only. Full MINIX build.sh remains
# gated. No downloads or installation; use the verified upstream archive.
set -eu
[ "$#" -eq 3 ] || {
    echo "usage: $0 32|64 /path/binutils-2.23.2.tar.bz2 new-external-build-directory" >&2
    exit 2
}
case "$1" in
    32) target=i586-elf32-minix ;;
    64) target=x86_64-elf64-minix ;;
    *) exit 2 ;;
esac
bits=$1
archive=$(CDPATH= cd -- "$(dirname "$2")" && pwd -P)/$(basename "$2")
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd -P)
parent=$(CDPATH= cd -- "$(dirname "$3")" && pwd -P)
out="$parent/$(basename "$3")"
case "$out" in "$root"|"$root/"*) echo 'Choose an external build directory' >&2; exit 2;; esac
test ! -e "$out"
test -f "$archive"
# GNU release tarball, signature verified against the published GNU keyring.
# Pin its bytes for offline repeatability, never fetch a replacement silently.
want=fe914e56fed7a9ec2eb45274b1f2e14b0d8b4f41906a5194eac6883cfe5c1097
if command -v sha256sum >/dev/null 2>&1; then
    actual=$(sha256sum "$archive"); actual=${actual%% *}
elif command -v sha256 >/dev/null 2>&1; then
    actual=$(sha256 -q "$archive")
else
    echo 'sha256sum or sha256 is required' >&2; exit 2
fi
[ "$actual" = "$want" ] || { echo 'Unexpected binutils archive SHA-256' >&2; exit 2; }
make=${MAKE:-make}
"$make" --version | grep -q '^GNU Make'
jobs=${JOBS:-2}
case "$jobs" in ''|*[!0-9]*) exit 2;; esac
[ "$jobs" -gt 0 ] || exit 2
mkdir "$out"
tar -xjf "$archive" -C "$out"
src="$out/binutils-2.23.2"
test -f "$src/configure"
cat "$root"/external/gpl3/binutils/patches/*.patch > "$out/patches.diff"
(cd "$src"; patch -p1 < "$out/patches.diff") > "$out/patch.log" 2>&1 ||
    { tail -60 "$out/patch.log" >&2; exit 1; }
mkdir "$out/build"
(
    cd "$out/build"
    "$src/configure" --target="$target" --disable-nls --disable-werror \
        --disable-gold --disable-gdb --disable-sim --disable-gprof \
        --disable-libssp --disable-libquadmath --disable-libgcj --disable-shared
    "$make" "-j$jobs" all-gas all-ld all-binutils
) > "$out/build.log" 2>&1 || { tail -60 "$out/build.log" >&2; exit 1; }
sh "$root/releasetools/test_x86_minix_binutils.sh" "$bits" "$out/build"
