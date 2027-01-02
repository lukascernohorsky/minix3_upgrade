#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
awk '/^archive_discard\(\)/ {p=1;n++} p{print} p&&/^}$/{p=0;exit} END{if(n!=1)exit 1}' "$root/releasetools/amd64_transfer/archiveqa.sh" > "$work/fragment"
. "$work/fragment"
cd "$work"
mkdir plain out
for file in fixture.tar members pax.log gzip.log pax-list.log decoded.tar fixture.tgz payload plain/payload out/payload; do printf '%s\n' ordinary > "$file"; done
if archive_discard; then exit 1; fi
if archive_discard fixture.tar missing; then exit 1; fi
test -f fixture.tar
ln -s payload link
if archive_discard fixture.tar link; then exit 1; fi
test -f fixture.tar && test -L link
archive_discard fixture.tar members pax.log gzip.log pax-list.log
for file in decoded.tar fixture.tgz payload plain/payload out/payload; do test "$(cat "$file")" = ordinary; done
archive_discard decoded.tar
for file in fixture.tgz payload plain/payload out/payload; do test "$(cat "$file")" = ordinary; done
archive_discard fixture.tgz
for file in payload plain/payload out/payload; do test "$(cat "$file")" = ordinary; done
echo 'PASS: actual archive scratch cleanup preserves both restored outputs and rejects invalid requests'
