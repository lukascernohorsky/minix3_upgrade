#!/bin/sh
# Validate the distfile named by the locked Tcl recipe before the offline
# core-only smoke. Do not fetch anything from inside the installed guest.
set -eu
[ "$#" -eq 3 ] || { echo 'usage: prepare-tcl-source.sh PKGSRC TCL_DISTFILE OUTPUT_DIR' >&2; exit 2; }
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
source=$1 distfile=$2 out=$3
commit=$(jq -er .commit "$here/pkgsrc-lock.json")
tree=$(jq -er .tree "$here/pkgsrc-lock.json")
[ "$(git -C "$source" rev-parse HEAD)" = "$commit" ]
[ "$(git -C "$source" rev-parse HEAD^{tree})" = "$tree" ]
[ "$(git -C "$source" rev-parse HEAD:lang/tcl)" = 03d552f96d577db05fd891bb0affd385a7506a74 ]
[ -f "$distfile" ] && [ ! -L "$distfile" ] || exit 1
[ -d "$out" ] && [ ! -L "$out" ] && [ -f "$out/SOURCE.txt" ] || exit 1
for name in tcl.tar TCL.txt TCL-SHA256 tcl-workspace.sh tcl-core-smoke.tcl tcl-core-sdk.c; do
    [ ! -e "$out/$name" ] && [ ! -L "$out/$name" ] || exit 1
done
# All three values are from the locked lang/tcl/distinfo.
[ "$(wc -c < "$distfile" | tr -d '[:space:]')" = 11816279 ]
[ "$(sha512sum "$distfile" | cut -d ' ' -f1)" = 949a66a6db613f85fc84f1f60b1034812c15f6549786aca8143d938feaa81e7d84a155757d5a4e83671b148870dc67fea8435c3dbb14b6c94973c7a63358a001 ]
[ "$(openssl dgst -blake2s256 "$distfile" | awk '{print $NF}')" = a37cc7b533404aa380843207c2b63e24206db21ca5bd3a4fb7d164e2dc60cbb3 ]
gzip -dc "$distfile" > "$out/tcl.tar"
printf '%s\n' '618ad1c5843f51cc85240f1583137cfaa21257779dd1a9b58ef347d796dc2fd4  tcl.tar' > "$out/TCL-SHA256"
for name in tcl-workspace.sh tcl-core-smoke.tcl tcl-core-sdk.c; do
    cp "$here/$name" "$out/$name"
    (cd "$out" && sha256sum "$name" >> TCL-SHA256)
done
(cd "$out" && sha256sum --strict -c TCL-SHA256)
printf 'pkgsrc_commit=%s\ntcl_recipe=03d552f96d577db05fd891bb0affd385a7506a74\ntcl_version=8.6.18\n' "$commit" > "$out/TCL.txt"
