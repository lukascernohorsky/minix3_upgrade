#!/bin/sh
set -eu

# Work relative to the script, including paths containing whitespace.
cd "$(dirname "$0")"
base=$(pwd)
archive=binutils-2.23.2.tar.bz2
URL="http://www.minix3.org/pkgsrc/distfiles/minix/3.4.0/$archive"
BACKUP_URL="https://ftp.gnu.org/gnu/binutils/$archive"

valid_dist() {
	test -s "$1/configure" &&
	    test -s "$1/bfd/elfxx-target.h" &&
	    test -s "$1/bfd/config.bfd" &&
	    test -s "$1/bfd/targmatch.sed" &&
	    test -s "$1/libiberty/Makefile.in" &&
	    test -s "$1/opcodes/Makefile.in"
}

if [ -d dist ]; then
	if ! valid_dist dist; then
		echo 'Incomplete Binutils dist tree; remove it and retry' >&2
		exit 1
	fi
	exit 0
fi

# Publish dist only after extraction, patching and validation succeed.
stage=$(mktemp -d "$base/.binutils-fetch.XXXXXX")
trap 'rm -rf "$stage"' 0
trap 'exit 1' 1 2 3 15
if [ ! -f "$archive" ]; then
	if command -v curl >/dev/null 2>&1; then
		curl -fL -o "$stage/$archive" "$URL" ||
		    curl -fL -o "$stage/$archive" "$BACKUP_URL"
	else
		ftp -o "$stage/$archive" "$URL" ||
		    ftp -o "$stage/$archive" "$BACKUP_URL"
	fi
	mv "$stage/$archive" "$archive"
fi

tar -oxjf "$base/$archive" -C "$stage"
cat "$base"/patches/* > "$stage/patches.diff"
(
	cd "$stage/binutils-2.23.2"
	patch -p1 < "$stage/patches.diff"
	cp "$base/files/yyscript.h" gold
	cp "$base/files/yyscript.c" gold
	rm -f ld/configdoc.texi
)
valid_dist "$stage/binutils-2.23.2"
mv "$stage/binutils-2.23.2" dist
