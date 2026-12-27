#!/bin/sh
# Host, verified local Git checkout; no fetch and no code execution from archive.
set -eu
[ "$#" -eq 3 ] || { echo 'usage: make-distfile.sh libai|agent|ide checkout output-directory' >&2; exit 2; }
component=$1; src=$2; dest=$3
case "$component" in libai|agent|ide) ;; *) echo 'BitKeeper uses its verified dist-core archive; do not generate a substitute' >&2; exit 2;; esac
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
row=$(awk -F '\t' -v k="$component" '$1==k { print; n++ } END { if(n!=1)exit 1 }' "$here/source-lock.tsv")
IFS=$(printf '\t') read -r name repo commit tree dist <<EOT
$row
EOT
[ "$(git -C "$src" rev-parse "$commit^{tree}")" = "$tree" ] || { echo 'wrong source tree' >&2; exit 1; }
mkdir -p "$dest"
tmp=$(mktemp -d "$dest/.source.XXXXXX"); trap 'rm -rf "$tmp"' 0
# Exact tree and fixed metadata; no working-tree content or nested build artifact.
git -C "$src" archive --format=tar --mtime=2026-12-27T00:00:00Z --prefix="$dist/" "$tree" > "$tmp/source.tar"
gzip -n -c "$tmp/source.tar" > "$tmp/$dist.tar.gz"
sh "$here/verify-distfile.sh" "$component" "$tmp/$dist.tar.gz"
[ ! -e "$dest/$dist.tar.gz" ] || cmp "$tmp/$dist.tar.gz" "$dest/$dist.tar.gz"
if [ ! -e "$dest/$dist.tar.gz" ]; then mv "$tmp/$dist.tar.gz" "$dest/$dist.tar.gz"; fi
