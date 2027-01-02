#!/bin/sh
# An actual static-only installation from the locked pkgsrc recipe's libz.a
# target and zlib.pc.in template. Not a package registration or fake metadata.
set -eu
[ "$#" -eq 2 ] || exit 2
source=$1 prefix=$2
case "$prefix" in /*) :;; *) exit 2;; esac
# The disposable prefix is a generated simple path, suitable for the same
# five sed substitutions that the locked recipe uses on its template.
case "$prefix" in *[!A-Za-z0-9_./-]*) exit 2;; esac
[ -d "$prefix" ] && [ ! -L "$prefix" ] || exit 1
for name in libz.a zlib.h zconf.h zlib.pc.in; do
    [ -f "$source/$name" ] && [ ! -L "$source/$name" ] || exit 1
done
grep -qx '#define ZLIB_VERSION "1.3.1"' "$source/zlib.h"
mkdir -p "$prefix/include" "$prefix/lib/pkgconfig"
for name in lib/libz.a include/zlib.h include/zconf.h lib/pkgconfig/zlib.pc; do
    [ ! -e "$prefix/$name" ] && [ ! -L "$prefix/$name" ] || exit 1
done
cp "$source/libz.a" "$prefix/lib/libz.a"
cp "$source/zlib.h" "$source/zconf.h" "$prefix/include/"
sed -e "s,@prefix@,$prefix,g" -e "s,@exec_prefix@,$prefix,g" \
    -e "s,@VERSION@,1.3.1,g" -e "s,@includedir@,$prefix/include,g" \
    -e "s,@libdir@,$prefix/lib,g" -e "s,@sharedlibdir@,$prefix/lib,g" \
    "$source/zlib.pc.in" > "$prefix/lib/pkgconfig/zlib.pc"
grep -qx 'Version: 1.3.1' "$prefix/lib/pkgconfig/zlib.pc"
