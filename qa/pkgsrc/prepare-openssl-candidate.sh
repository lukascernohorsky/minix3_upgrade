#!/bin/sh
# Independent, explicitly selected official upstream candidate preparation.
# This never changes the locked pkgsrc recipe or downloads from the guest.
set -eu
[ "$#" -eq 3 ] || { echo 'usage: prepare-openssl-candidate.sh VERSION RELEASE_FILES NEW_OUTPUT_DIR' >&2; exit 2; }
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
version=$1 source=$2 out=$3
case "$version" in 4.1.1|3.5.10) :;; *) echo 'unknown OpenSSL candidate; no automatic fallback' >&2; exit 2;; esac
lock="$here/openssl-candidates.json"
value() { jq -er --arg ver "$version" --arg field "$1" '.candidates[$ver][$field]' "$lock"; }
name=$(value filename)
sha=$(value official_sha256)
sha512=$(value measured_sha512)
tarsha=$(value measured_tar_sha256)
role=$(value role)
subkey=$(value signing_subkey_fingerprint)
primary=$(jq -er .signing_primary_fingerprint "$lock")
date=$(value released)
for path in "$source/$name" "$source/$name.asc" "$source/$name.sha256" "$source/pubkeys.asc"; do
    [ -f "$path" ] && [ ! -L "$path" ] || exit 1
done
[ ! -e "$out" ] && [ ! -L "$out" ] || exit 1
[ "$(wc -c < "$source/$name" | tr -d '[:space:]')" = "$(value bytes)" ]
[ "$(sha256sum "$source/$name" | cut -d ' ' -f1)" = "$sha" ]
[ "$(sha512sum "$source/$name" | cut -d ' ' -f1)" = "$sha512" ]
[ "$(sha256sum "$source/$name.asc" | cut -d ' ' -f1)" = "$(value signature_sha256)" ]
# The official checksum file must name this exact archive and locked digest.
[ "$(cat "$source/$name.sha256")" = "$sha *$name" ]
# Authoritative public certificate only, isolated public-key ring, no key
# agent or auto retrieval, and no use of the caller's personal trust store.
work=$(mktemp -d "${TMPDIR:-/tmp}/openssl-candidate-verify.XXXXXX")
trap 'rm -rf "$work"' 0
trap 'exit 1' 1 2 15
mkdir -m 700 "$work/gnupg"
export GNUPGHOME="$work/gnupg"
gpg --batch --no-autostart --dearmor --output "$work/pubring.gpg" "$source/pubkeys.asc"
gpg --batch --no-autostart --no-default-keyring --keyring "$work/pubring.gpg" --with-colons --fingerprint "$primary" > "$work/fingerprint"
grep -Fx "fpr:::::::::$primary:" "$work/fingerprint" >/dev/null
gpg --batch --no-autostart --no-auto-key-retrieve --no-default-keyring --keyring "$work/pubring.gpg" --status-fd 1 --verify "$source/$name.asc" "$source/$name" > "$work/status"
awk -v subkey="$subkey" -v primary="$primary" -v released="$date" '$1=="[GNUPG:]" && $2=="VALIDSIG" && $3==subkey && $4==released && $NF==primary {ok++} END{exit ok!=1}' "$work/status"
mkdir "$out"
gzip -dc "$source/$name" > "$out/openssl.tar"
printf '%s  openssl.tar\n' "$tarsha" > "$out/OPENSSL-SHA256"
cp "$here/openssl-core-smoke.c" "$out/openssl-core-smoke.c"
cp "$here/openssl-native-posix.c" "$here/openssl-native-options.sh" "$out/"
cp "$here/verify-openssl-medium.pl" "$here/verify-openssl-config.sh" "$out/"
(cd "$out" && sha256sum openssl-core-smoke.c openssl-native-posix.c openssl-native-options.sh verify-openssl-medium.pl verify-openssl-config.sh >> OPENSSL-SHA256 && sha256sum --strict -c OPENSSL-SHA256)
printf 'version=%s\nrole=%s\nsource_sha256=%s\nsource_tar_sha256=%s\nsigning_primary=%s\nsigning_subkey=%s\n' "$version" "$role" "$sha" "$tarsha" "$primary" "$subkey" > "$out/OPENSSL-CANDIDATE.txt"
printf 'OPENSSL_CANDIDATE_SOURCE_VERIFIED %s %s\n' "$version" "$role"
