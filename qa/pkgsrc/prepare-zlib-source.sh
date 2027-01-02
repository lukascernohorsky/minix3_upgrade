#!/bin/sh
# The locked pkgsrc zlib recipe has DISTFILES empty and uses its vendored
# files/ tree. Archive those exact Git objects, not a local worktree or URL.
set -eu
[ "$#" -eq 2 ] || { echo 'usage: prepare-zlib-source.sh PKGSRC OUTPUT_DIR' >&2; exit 2; }
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
source=$1 out=$2
commit=$(jq -er .commit "$here/pkgsrc-lock.json")
tree=$(jq -er .tree "$here/pkgsrc-lock.json")
[ "$(git -C "$source" rev-parse HEAD)" = "$commit" ]
[ "$(git -C "$source" rev-parse HEAD^{tree})" = "$tree" ]
[ "$(git -C "$source" rev-parse HEAD:devel/zlib)" = 26353ab1a5d3ea6c843feb1b7202bbf695ea9598 ]
[ "$(git -C "$source" rev-parse HEAD:devel/zlib/files)" = 9942e33600f3dd79bb47144e5731e1d7d18ef72f ]
[ -d "$out" ] && [ ! -L "$out" ] && [ -f "$out/SOURCE.txt" ] || exit 1
for name in zlib.tar ZLIB.txt ZLIB-SHA256 stage-zlib-core.sh zlib-core-sdk.c; do
    [ ! -e "$out/$name" ] && [ ! -L "$out/$name" ] || exit 1
done
git -C "$source" archive --format=tar --mtime=2026-12-27T00:00:00Z --prefix=zlib/ HEAD:devel/zlib/files > "$out/zlib.tar"
printf '%s\n' 'd3c172e73580dfe28009f77e5aaf17ccd49378e24e8e2f76fc7df4755a2523cd  zlib.tar' > "$out/ZLIB-SHA256"
for name in stage-zlib-core.sh zlib-core-sdk.c; do
    cp "$here/$name" "$out/$name"
    (cd "$out" && sha256sum "$name" >> ZLIB-SHA256)
done
(cd "$out" && sha256sum --strict -c ZLIB-SHA256)
printf 'pkgsrc_commit=%s\nzlib_recipe=26353ab1a5d3ea6c843feb1b7202bbf695ea9598\nzlib_tree=9942e33600f3dd79bb47144e5731e1d7d18ef72f\nzlib_version=1.3.1\n' "$commit" > "$out/ZLIB.txt"
