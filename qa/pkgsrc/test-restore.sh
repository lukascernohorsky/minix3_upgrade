#!/bin/sh
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
w=$(mktemp -d); trap 'rm -rf "$w"' 0
cd "$w"; truncate -s 4294967296 sata.img; printf 'inert' | dd of=sata.img conv=notrunc status=none
tar --sparse -czf sata.tar.gz sata.img; sha256sum sata.tar.gz > SHA256SUMS; zip -q good.zip SHA256SUMS sata.tar.gz
pin() { jq -n --arg hash "$(sha256sum "$1" | awk '{print $1}')" '{installed_sata:{sha256:$hash}}' > pin.json; }
expect_fail() { if "$@" >/dev/null 2>&1; then echo "unexpected success: $*" >&2; exit 1; fi; }
pin good.zip; sh "$here/restore-minix-sata.sh" pin.json good.zip restored; [ "$(head -c5 restored/sata.img)" = inert ]; cmp sata.img restored/sata.img
expect_fail sh "$here/restore-minix-sata.sh" pin.json good.zip restored
cp good.zip bad.zip; printf x >> bad.zip; expect_fail sh "$here/restore-minix-sata.sh" pin.json bad.zip corrupted
printf x > extra; zip -q extra.zip SHA256SUMS sata.tar.gz extra; pin extra.zip; expect_fail sh "$here/restore-minix-sata.sh" pin.json extra.zip extra-out
printf 'not a checksum\n' > SHA256SUMS; zip -q inner.zip SHA256SUMS sata.tar.gz; pin inner.zip; expect_fail sh "$here/restore-minix-sata.sh" pin.json inner.zip inner-out
printf x > other; tar -czf sata.tar.gz other; sha256sum sata.tar.gz > SHA256SUMS; zip -q wrongmember.zip SHA256SUMS sata.tar.gz; pin wrongmember.zip; expect_fail sh "$here/restore-minix-sata.sh" pin.json wrongmember.zip member-out
echo 'RESTORE_METADATA_MODEL_PASS (inert sparse disk, no boot)'
