#!/bin/sh
# Host-only actual POSIX fixture and inert control-flow tests. No MINIX claim.
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
realcc=$(command -v cc)
work=$(mktemp -d "${TMPDIR:-/tmp}/openssl-option-test.XXXXXX")
trap 'rm -rf "$work"' 0
trap 'exit 1' 1 2 15
cd "$work"
"$realcc" -std=c99 -D_POSIX_C_SOURCE=200809L -D_NETBSD_SOURCE=1 -Wall -Wextra -Werror "$here/openssl-native-posix.c" -o posix
./posix
sh "$here/openssl-native-options.sh" actual-options
mkdir mock
cat >mock/cc <<'SH'
#!/bin/sh
set -eu
case "$*" in
    *pthread.c*) exit 1 ;;
esac
exec "$REALCC" "$@"
SH
chmod +x mock/cc
export REALCC="$realcc"
PATH="$work/mock:$PATH" sh "$here/openssl-native-options.sh" unavailable-options
grep -Eq '(^| )no-threads( |$)' unavailable-options
cat >mock/cc <<'SH'
#!/bin/sh
set -eu
case "$*" in
    *pthread.c*)
        while [ "$#" -gt 0 ]; do
            if [ "$1" = -o ]; then shift; printf '#!/bin/sh\nexit 1\n' > "$1"; chmod +x "$1"; exit 0; fi
            shift
        done
        exit 1 ;;
esac
exec "$REALCC" "$@"
SH
if PATH="$work/mock:$PATH" sh "$here/openssl-native-options.sh" runtime-failure-options; then
    echo 'runtime failure incorrectly accepted' >&2; exit 1
fi
[ ! -e runtime-failure-options ]
printf 'OPENSSL_OPTIONAL_API_HOST_MODEL_OK (not native MINIX)\n'
