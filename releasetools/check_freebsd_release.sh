#!/bin/sh
# Check the actual kernel and installed userland release strings.
set -eu
is_supported_freebsd_release()
{
    version=$1
    case "$version" in *'
'*) return 1;; esac
    printf '%s\n' "$version" | grep -Eq '^[1-9][0-9]*\.(0|[1-9][0-9]*)-RELEASE(-p[0-9]+)?$' || return 1
    major=${version%%.*}
    minor=${version#*.}
    minor=${minor%%-*}
    [ "$major" -gt 15 ] || { [ "$major" -eq 15 ] && [ "$minor" -ge 2 ]; }
}
if [ "$#" -eq 1 ] && [ "$1" = --native-host ]; then
    os=$(uname -s) || { echo 'Cannot determine host OS' >&2; exit 2; }
    [ "$os" = FreeBSD ] || { echo 'FreeBSD native host required' >&2; exit 2; }
    kernel=$(freebsd-version -r) || { echo 'Cannot determine running FreeBSD kernel' >&2; exit 2; }
    userland=$(freebsd-version -u) || { echo 'Cannot determine installed FreeBSD userland' >&2; exit 2; }
    set -- "$kernel" "$userland"
fi
[ "$#" -eq 2 ] || { echo 'usage: check_freebsd_release.sh --native-host|kernel-release userland-release' >&2; exit 2; }
printf 'FreeBSD running kernel: %s; installed userland: %s\n' "$1" "$2"
if ! is_supported_freebsd_release "$1" || ! is_supported_freebsd_release "$2"; then
    echo 'FreeBSD 15.2-RELEASE or later RELEASE (kernel and userland) required' >&2
    exit 2
fi
