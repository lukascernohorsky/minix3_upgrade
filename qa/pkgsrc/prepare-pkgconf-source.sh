#!/bin/sh
# Validate the distfile named by the exact locked pkgsrc recipe before
# handing over a plain tar archive (no guest download or gzip dependency).
set -eu
[ "$#" -eq 3 ] || { echo 'usage: prepare-pkgconf-source.sh PKGSRC PKGCONF_DISTFILE BMAKE_OUTPUT_DIR' >&2; exit 2; }
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
source=$1 distfile=$2 out=$3
commit=$(jq -er .commit "$here/pkgsrc-lock.json")
tree=$(jq -er .tree "$here/pkgsrc-lock.json")
[ "$(git -C "$source" rev-parse HEAD)" = "$commit" ]
[ "$(git -C "$source" rev-parse HEAD^{tree})" = "$tree" ]
[ "$(git -C "$source" rev-parse HEAD:devel/pkgconf)" = 1201c72202d5a3c3bd42df65422939c7a8b33962 ]
[ -f "$distfile" ] && [ ! -L "$distfile" ] || exit 1
[ -d "$out" ] && [ ! -L "$out" ] && [ -f "$out/SOURCE.txt" ] || exit 1
for name in pkgconf.tar PKGCONF.txt PKGCONF-SHA256 probe-pkgconf-readlink.sh; do
    [ ! -e "$out/$name" ] && [ ! -L "$out/$name" ] || exit 1
done
# All three values are from the locked devel/pkgconf/distinfo.
[ "$(wc -c < "$distfile" | tr -d '[:space:]')" = 628730 ]
[ "$(sha512sum "$distfile" | cut -d ' ' -f1)" = b6b268e6ebbdedcb52bd1dc9a04519838e352553eead10842955dce97088195f43bab366ea1a2209ba3bc48ba5a49591131768df03401b63219b9842235af101 ]
[ "$(openssl dgst -blake2s256 "$distfile" | awk '{print $NF}')" = 13fed29350c35af212a850980c8a734d828cddd0817024717d140b829c6643f1 ]
# Verify the prepared plain tar independently as well as the original distfile.
gzip -dc "$distfile" > "$out/pkgconf.tar"
printf '%s\n' 'e9861e44e149a6b37e4c810edabec555735b08f1b9cbf42fe094453c3e81bc2f  pkgconf.tar' > "$out/PKGCONF-SHA256"
# The repository's small native API probe is part of the checked source ISO,
# not a patch to the upstream tar or a replacement for libc.
cp "$here/probe-pkgconf-readlink.sh" "$out/probe-pkgconf-readlink.sh"
(cd "$out" && sha256sum probe-pkgconf-readlink.sh >> PKGCONF-SHA256 && sha256sum --strict -c PKGCONF-SHA256)
printf 'pkgsrc_commit=%s\npkgconf_recipe=1201c72202d5a3c3bd42df65422939c7a8b33962\npkgconf_version=3.0.11\n' "$commit" > "$out/PKGCONF.txt"
