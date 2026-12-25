#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
check() { sh releasetools/check_freebsd_release.sh "$@" >/dev/null 2>&1; }
for good in 15.2-RELEASE 15.2-RELEASE-p7 15.3-RELEASE 16.0-RELEASE 16.1-RELEASE-p2; do
    check "$good" "$good"
done
for bad in 14.5-RELEASE 15.0-RELEASE 15.1-RELEASE-p99 15.2-STABLE 15.2-CURRENT 15.2-RC1 15.2-BETA1 15.2 15.02-RELEASE ''; do
    if check "$bad" 15.2-RELEASE || check 15.2-RELEASE "$bad"; then
        echo "Unexpected acceptance: $bad" >&2; exit 1
    fi
done
echo 'PASS: FreeBSD RELEASE baseline accepts patches/later releases and rejects old or prerelease kernel/userland'
