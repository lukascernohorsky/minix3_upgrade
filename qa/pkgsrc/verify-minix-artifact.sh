#!/bin/sh
set -eu
[ "$#" -eq 2 ] || { echo 'usage: verify-minix-artifact.sh baseline.json installed-sata.zip' >&2; exit 2; }
expected=$(jq -er '.installed_sata.sha256 | select(test("^[0-9a-f]{64}$"))' "$1")
actual=$(sha256sum "$2" | awk '{print $1}')
[ "$actual" = "$expected" ] || { echo 'MINIX artifact checksum mismatch' >&2; exit 1; }
# Verify bytes only; actual guest boot and in-guest tests are separate.
printf '%s\n' "MINIX_ARTIFACT_VERIFIED $actual"
