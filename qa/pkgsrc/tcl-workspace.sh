#!/bin/sh
# Select a disposable guest work directory with sufficient available space.
# The caller supplies only the existing private QA root and prefix; never
# overwrite installed files, mount devices or use network-backed directories.
set -eu
[ "$#" -eq 2 ] || exit 2
qa=$1 prefix=$2
space() {
    df -Pk "$1" | awk -v min="$2" 'NR==2 && $4 ~ /^[0-9]+$/ && $4>=min {ok=1} END{exit !ok}'
}
[ -d "$qa" ] && [ -d "$prefix" ] || exit 1
# The host core proof uses about 72 MiB for unpack/build/install. Keep at
# least 32 MiB for the existing prefix and 128 MiB for source/build scratch.
if ! space "$prefix" 32768; then
    echo 'Tcl staged prefix needs 32 MiB free' >&2
    exit 1
fi
for d in "$qa" /home /usr; do
    if [ -d "$d" ] && space "$d" 131072; then
        df -Pk "$d" >&2
        mktemp -d "$d/minix-tcl-qa.XXXXXX"
        exit
    fi
done
echo 'Tcl build workspace needs 128 MiB free' >&2
exit 1
