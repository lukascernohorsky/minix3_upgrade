#!/bin/sh
set -eu
[ "$#" -eq 2 ] || exit 2
case "$1" in libai|agent|ide|bitkeeper) ;; *) exit 2;; esac
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
f=$2; n=${f##*/}; meta=$here/overlay/devel/$1/distinfo
[ -f "$f" ] && [ -f "$meta" ] || exit 1
s=$(openssl dgst -blake2s256 "$f" | awk '{print $NF}')
h=$(sha512sum "$f" | awk '{print $1}')
z=$(wc -c < "$f" | tr -d '[:space:]')
grep -Fx "BLAKE2s ($n) = $s" "$meta" >/dev/null
grep -Fx "SHA512 ($n) = $h" "$meta" >/dev/null
grep -Fx "Size ($n) = $z bytes" "$meta" >/dev/null
gzip -t "$f"
printf '%s\n' "DISTFILE_VERIFIED $1 $h"
