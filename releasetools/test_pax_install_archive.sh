#!/bin/sh
# Actual checked-out host nbpax and host gzip, ordinary local archives only.
# This does not execute target pax/gzip or stage a release set.
set -eu
[ "$#" -eq 1 ] || exit 2
case "$1" in /*) pax=$1;; *) pax="$PWD/$1";; esac
[ -x "$pax" ] || exit 2
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
umask 077
mkdir -p "$work/src/tree/sub" "$work/plain" "$work/gzip" "$work/links"
printf 'pax\000fixture\n' > "$work/src/tree/payload"
printf 'nested\n' > "$work/src/tree/sub/file"
chmod 0751 "$work/src/tree/payload"
ln "$work/src/tree/payload" "$work/src/tree/copy"
(cd "$work/src" && "$pax" -w -O -x ustar -f "$work/fixture.tar" tree)
"$pax" -O -E 0 < "$work/fixture.tar" > "$work/listing"
grep -Fxq tree/payload "$work/listing"
grep -Fxq tree/sub/file "$work/listing"
gzip -c "$work/fixture.tar" > "$work/fixture.tgz"
(cd "$work/plain" && "$pax" -Or -f "$work/fixture.tar" -pe)
(cd "$work/gzip" && "$pax" -Orz -f "$work/fixture.tgz" -pe)
for dest in plain gzip; do
    cmp "$work/src/tree/payload" "$work/$dest/tree/payload"
    cmp "$work/src/tree/payload" "$work/$dest/tree/copy"
    cmp "$work/src/tree/sub/file" "$work/$dest/tree/sub/file"
    test "$work/$dest/tree/copy" -ef "$work/$dest/tree/payload"
    case $(uname -s) in
      Linux) mode=$(stat -c %a "$work/$dest/tree/payload");;
      *) mode=$(stat -f %Lp "$work/$dest/tree/payload");;
    esac
    test "$mode" = 751
    echo "PASS: actual host nbpax ordinary local $dest round trip with hard link and mode"
done
# Separate symlink test does not require the host to chmod symlinks.
ln -s ../payload "$work/src/tree/sub/link"
(cd "$work/src" && "$pax" -w -O -x ustar -f "$work/links.tar" tree)
(cd "$work/links" && "$pax" -Or -f "$work/links.tar")
test "$(readlink "$work/links/tree/sub/link")" = ../payload
echo 'PASS: actual host nbpax local symbolic link (no symlink metadata claim)'
