#!/bin/sh
# Build the source-only handoff from the exact reviewed pkgsrc tree.
set -eu
[ "$#" -eq 2 ] || { echo 'usage: prepare-bmake-source.sh PKGSRC NEW_OUTPUT_DIR' >&2; exit 2; }
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
source=$1 out=$2
commit=$(jq -er .commit "$here/pkgsrc-lock.json")
tree=$(jq -er .tree "$here/pkgsrc-lock.json")
[ "$(git -C "$source" rev-parse HEAD)" = "$commit" ]
[ "$(git -C "$source" rev-parse HEAD^{tree})" = "$tree" ]
# The two reviewed subtree identities are independent of any working changes.
[ "$(git -C "$source" rev-parse HEAD:devel/bmake/files)" = 03aeb967b6d9ac7ed95b1fe5ecb47ab6289f2f54 ]
[ "$(git -C "$source" rev-parse HEAD:pkgtools/bootstrap-mk-files/files)" = d64ce561ac6d734dcb9904751f6db07c05bbec44 ]
[ ! -e "$out" ] && [ ! -L "$out" ]
mkdir "$out"
# Archive Git objects, not a dirty or floating worktree. Keep both trees in
# separate tar files to avoid trusting nonstandard tar concatenation behavior.
git -C "$source" archive --format=tar --mtime=2026-12-27T00:00:00Z --prefix=bmake/ HEAD:devel/bmake/files > "$out/bmake.tar"
git -C "$source" archive --format=tar --mtime=2026-12-27T00:00:00Z --prefix=mkfiles/ HEAD:pkgtools/bootstrap-mk-files/files > "$out/mkfiles.tar"
cat > "$out/SHA256SUMS" <<'SUMS'
fad6e94267a46d3bab741a4132cbbe9eb6aa2971fad432cebb5d9115a427b9b7  bmake.tar
85645859c75f0b5ce407856de1bc8ad588f6bff83203899dd1d4b7e19829ea55  mkfiles.tar
SUMS
(cd "$out" && sha256sum --strict -c SHA256SUMS)
printf 'pkgsrc_commit=%s\npkgsrc_tree=%s\nbmake_tree=03aeb967b6d9ac7ed95b1fe5ecb47ab6289f2f54\nmkfiles_tree=d64ce561ac6d734dcb9904751f6db07c05bbec44\n' "$commit" "$tree" > "$out/SOURCE.txt"
