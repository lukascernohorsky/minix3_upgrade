#!/bin/sh
# Host, verified artifact; writes only a new output directory. Never boots guest.
set -eu
[ "$#" -eq 3 ] || { echo 'usage: restore-minix-sata.sh baseline.json installed-sata.zip new-directory' >&2; exit 2; }
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
case "$3" in /*) out=$3;; *) out=$PWD/$3;; esac
[ ! -e "$out" ] && [ ! -L "$out" ] || { echo 'output already exists' >&2; exit 1; }
sh "$here/verify-minix-artifact.sh" "$1" "$2"
[ "$(unzip -Z1 "$2" | LC_ALL=C sort)" = "$(printf '%s\n' SHA256SUMS sata.tar.gz)" ] || { echo 'unexpected ZIP inventory' >&2; exit 1; }
work=$(mktemp -d "$(dirname "$out")/.minix-sata.XXXXXX"); trap 'rm -rf "$work"' 0
unzip -p "$2" sata.tar.gz > "$work/sata.tar.gz"
expected=$(unzip -p "$2" SHA256SUMS | awk 'NF==2 && $2=="sata.tar.gz" && length($1)==64 && $1 !~ /[^0-9a-f]/ {print $1; n++} END {if(NR!=1||n!=1)exit 1}')
actual=$(sha256sum "$work/sata.tar.gz" | awk '{print $1}')
[ "$expected" = "$actual" ] || { echo 'inner checksum mismatch' >&2; exit 1; }
[ "$(tar -tzf "$work/sata.tar.gz")" = sata.img ] || { echo 'unexpected tar inventory' >&2; exit 1; }
[ "$(tar -tvzf "$work/sata.tar.gz" | cut -c1)" = '-' ] || { echo 'not a regular disk image' >&2; exit 1; }
# Qualified CI produces a 4 GiB sparse installed SATA fixture; retain sparse holes.
mkdir "$work/out"; tar --sparse -xzf "$work/sata.tar.gz" -C "$work/out" sata.img
[ -f "$work/out/sata.img" ] && [ ! -L "$work/out/sata.img" ] && [ "$(stat -c %s "$work/out/sata.img")" = 4294967296 ]
cp "$1" "$work/out/minix-baseline.json"
mv -T "$work/out" "$out"
echo "MINIX_SATA_RESTORED $out/sata.img (not boot qualification)"
