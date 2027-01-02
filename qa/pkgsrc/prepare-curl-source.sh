#!/bin/sh
# Validate the distfile named by the locked curl recipe before the offline
# no-TLS core smoke. Preserve the upstream archive and exact source identity.
set -eu
[ "$#" -eq 3 ] || { echo 'usage: prepare-curl-source.sh PKGSRC CURL_DISTFILE OUTPUT_DIR' >&2; exit 2; }
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
source=$1 distfile=$2 out=$3
commit=$(jq -er .commit "$here/pkgsrc-lock.json")
tree=$(jq -er .tree "$here/pkgsrc-lock.json")
[ "$(git -C "$source" rev-parse HEAD)" = "$commit" ]
[ "$(git -C "$source" rev-parse HEAD^{tree})" = "$tree" ]
[ "$(git -C "$source" rev-parse HEAD:www/curl)" = 40065ba7a1db15c9327b5f7d2fe9fadee7da8eca ]
[ -f "$distfile" ] && [ ! -L "$distfile" ] || exit 1
[ -d "$out" ] && [ ! -L "$out" ] && [ -f "$out/SOURCE.txt" ] || exit 1
for name in curl.tar CURL.txt CURL-SHA256 curl-core-sdk.c; do
    [ ! -e "$out/$name" ] && [ ! -L "$out/$name" ] || exit 1
done
# All three values are from the locked www/curl/distinfo.
[ "$(wc -c < "$distfile" | tr -d '[:space:]')" = 3043492 ]
[ "$(sha512sum "$distfile" | cut -d ' ' -f1)" = 531973c6eaaa93bb8951c8f8a9e625eead002f729fa4a9cc6dd1d57f11df1f3c4e9f24d6c494e122a876034248dce4817b67c724ac429b44707225afd30da52c ]
[ "$(openssl dgst -blake2s256 "$distfile" | awk '{print $NF}')" = 865af81169de3c643ff5e401b56bbe0f4796c1c45f555328ab826ffd13c82e81 ]
xz -dc "$distfile" > "$out/curl.tar"
printf '%s\n' '7406b98f128d6c0e5fc88457c3f428c4dfbb8a1fbff6f1e4a3bcd106230421db  curl.tar' > "$out/CURL-SHA256"
cp "$here/curl-core-sdk.c" "$out/curl-core-sdk.c"
(cd "$out" && sha256sum curl-core-sdk.c >> CURL-SHA256 && sha256sum --strict -c CURL-SHA256)
printf 'pkgsrc_commit=%s\ncurl_recipe=40065ba7a1db15c9327b5f7d2fe9fadee7da8eca\ncurl_version=8.24.0\n' "$commit" > "$out/CURL.txt"
