#!/bin/sh
# Validate the distfile named by the locked GNU make recipe before the
# offline build-tool prerequisite proof. Preserve the upstream archive.
set -eu
[ "$#" -eq 3 ] || { echo 'usage: prepare-gmake-source.sh PKGSRC GMAKE_DISTFILE OUTPUT_DIR' >&2; exit 2; }
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
source=$1 distfile=$2 out=$3
commit=$(jq -er .commit "$here/pkgsrc-lock.json")
tree=$(jq -er .tree "$here/pkgsrc-lock.json")
[ "$(git -C "$source" rev-parse HEAD)" = "$commit" ]
[ "$(git -C "$source" rev-parse HEAD^{tree})" = "$tree" ]
[ "$(git -C "$source" rev-parse HEAD:devel/gmake)" = e5f3d0589d536f650cd0ccf2f0c0c5a7bf1f1241 ]
[ -f "$distfile" ] && [ ! -L "$distfile" ] || exit 1
[ -d "$out" ] && [ ! -L "$out" ] && [ -f "$out/SOURCE.txt" ] || exit 1
for name in gmake.tar GMAKE.txt GMAKE-SHA256 gmake-core-smoke.sh probe-gmake-confstr.sh; do
    [ ! -e "$out/$name" ] && [ ! -L "$out/$name" ] || exit 1
done
# All three values are from the locked devel/gmake/distinfo.
[ "$(wc -c < "$distfile" | tr -d '[:space:]')" = 2348200 ]
[ "$(sha512sum "$distfile" | cut -d ' ' -f1)" = 145260cbd6a8226cef3dfef0c8baba31847beaebc7e6b65d39d02715fd4f4cab9b139b6c3772e550088d4f9ae80c6d3ed20b9a7664c693644dfb96b4cb60e67c ]
[ "$(openssl dgst -blake2s256 "$distfile" | awk '{print $NF}')" = 7a4c4b3044fc22063849216e62500d329566297dd5a8fbf2ad6e7b888d31206f ]
gzip -dc "$distfile" > "$out/gmake.tar"
printf '%s\n' '257100c00d7c33228e5581464deef42cb86e86250094ea2ddfe0034536e4c556  gmake.tar' > "$out/GMAKE-SHA256"
for name in gmake-core-smoke.sh probe-gmake-confstr.sh; do
    cp "$here/$name" "$out/$name"
    (cd "$out" && sha256sum "$name" >> GMAKE-SHA256)
done
(cd "$out" && sha256sum --strict -c GMAKE-SHA256)
printf 'pkgsrc_commit=%s\ngmake_recipe=e5f3d0589d536f650cd0ccf2f0c0c5a7bf1f1241\ngmake_version=4.4.1\n' "$commit" > "$out/GMAKE.txt"
