#!/bin/sh
# Shared host source preparation for the existing FreeBSD/Debian i386 lanes.
# Source this file before the cross-tool stage; bootstrap and preflight do
# not call it. A prepared tree is checked structurally, not reauthenticated.
minix_prepare_tool_sources()
(
    set -eu
    [ "$#" -eq 2 ] || exit 2
    stage_host=$1
    stage_work=$2
    case "$stage_host" in freebsd|debian) :;; *) exit 2;; esac
    test -d "$stage_work" || exit 2
    verify_archive()
    (
        archive=$1; expected=$2
        { test -f "$archive" && test -s "$archive" && test ! -L "$archive"; } || return 1
        case "$stage_host" in
            freebsd) checksum=$(sha256 -q "$archive") || return 1;;
            debian) checksum=$(sha256sum "$archive") || return 1; checksum=${checksum%% *};;
        esac
        [ "$checksum" = "$expected" ] || {
            printf 'Unexpected SHA256 for %s\n' "$archive" >&2; return 1
        }
    )
    prepare_archive()
    (
        archive=$1; expected=$2; url=$3
        if [ ! -e "$archive" ] && [ ! -L "$archive" ]; then
            incoming="$stage_work/${archive##*/}"
            { test ! -e "$incoming" && test ! -L "$incoming"; } || return 1
            curl --fail --silent --show-error --location --retry 3 "$url" -o "$incoming" || return 1
            verify_archive "$incoming" "$expected" || return 1
            mv "$incoming" "$archive" || return 1
        fi
        verify_archive "$archive" "$expected"
    )
    if [ ! -d external/gpl3/binutils/dist ]; then
        prepare_archive external/gpl3/binutils/binutils-2.23.2.tar.bz2 \
            fe914e56fed7a9ec2eb45274b1f2e14b0d8b4f41906a5194eac6883cfe5c1097 \
            https://mirrors.kernel.org/gnu/binutils/binutils-2.23.2.tar.bz2 || exit 1
    fi
    # The existing fetch script uses the verified local archive (or
    # structurally validates an already prepared dist tree).
    sh external/gpl3/binutils/fetch.sh || exit 1
    if [ ! -d gnu/dist/texinfo ]; then
        prepare_archive gnu/dist/texinfo-4.8.tar.bz2 \
            f6bb61fb9c1d6a65523c786a4a74ab61e455420469e09a86929f2d403d9a21bb \
            https://ftp.gnu.org/gnu/texinfo/texinfo-4.8.tar.bz2 || exit 1
        sh gnu/dist/fetch.sh || exit 1
    fi
    for source in info/makedoc.c lib/xexit.c lib/xmalloc.c lib/xstrdup.c; do
        test -s "gnu/dist/texinfo/$source" || {
            printf 'Incomplete Texinfo tree: %s\n' "$source" >&2; exit 1
        }
    done
)

minix_host_build_tools()
{
    # No recursive tool build can start if preparation failed.
    minix_prepare_tool_sources "$@" || return
    host_build tools
}
