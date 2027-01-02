#!/bin/sh
# Select a disposable guest work directory with sufficient available space.
# The caller supplies only the existing private QA root and prefix; never
# overwrite installed files, mount devices or use network-backed directories.
set -eu
[ "$#" -eq 2 ] || [ "$#" -eq 3 ] || exit 2
qa=$1 prefix=$2 kind=${3:-tcl}
case "$kind" in tcl|curl|zlib|gmake|perl|openssl) :;; *) exit 2;; esac
space() {
    df -Pk "$1" | awk -v min="$2" 'NR==2 && $4 ~ /^[0-9]+$/ && $4>=min {ok=1} END{exit !ok}'
}
[ -d "$qa" ] && [ -d "$prefix" ] || exit 1
# Core source/build scratch uses less than 80 MiB for the earlier proofs.
# Perl needs a larger scratch area and its own installation prefix inside
# that scratch, rather than filling the small existing base-root prefix.
minimum=131072
if [ "$kind" = perl ]; then minimum=786432; fi
if [ "$kind" = openssl ]; then minimum=524288; fi
if [ "$kind" != perl ] && [ "$kind" != openssl ] && ! space "$prefix" 32768; then
    echo "$kind staged prefix needs 32 MiB free" >&2
    exit 1
fi
for d in "$qa" /home /usr; do
    if [ -d "$d" ] && space "$d" "$minimum"; then
        df -Pk "$d" >&2
        mktemp -d "$d/minix-$kind-qa.XXXXXX"
        exit
    fi
done
echo "$kind build workspace needs $minimum KiB free" >&2
exit 1
