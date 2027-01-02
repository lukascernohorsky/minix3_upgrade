#!/bin/sh
# Host-only model: run the actual patched public-header branch using the host
# compiler/headers and compare generated Errno constants to the C truth.
set -eu
[ "$#" -eq 1 ] || exit 2
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
case "$1" in /*) archive=$1;; *) archive=$(pwd)/$1;; esac
work=$(mktemp -d "${TMPDIR:-/tmp}/perl-errno-test.XXXXXX")
trap 'rm -rf "$work"' 0
trap 'exit 1' 1 2 15
cd "$work"
tar xf "$archive" perl-5.44.0/ext/Errno/Errno_pm.PL
cd perl-5.44.0/ext/Errno
sh "$here/patch-perl-errno.sh" Errno_pm.PL
if sh "$here/patch-perl-errno.sh" Errno_pm.PL; then exit 1; fi
# Explicit branch model only; Config and headers remain the actual host's.
perl -MExtUtils::MakeMaker -MConfig -e 'local $^O="minix"; my $r=do "./Errno_pm.PL"; die "generator: $@ $!" unless $r;'
cc -std=c99 -Wall -Wextra -Werror "$here/perl-native-time-probe.c" -o time-probe
./time-probe errno > expected.txt
perl -I. -MErrno -e 'print join(" ", Errno::ENOENT(), Errno::EINVAL(), Errno::EAGAIN(), Errno::EBADF(), Errno::EEXIST(), Errno::EINTR()), "\n"' > actual.txt
cmp expected.txt actual.txt
printf '%s\n' 'PERL_ERRNO_PUBLIC_HEADER_HOST_MODEL_OK (not native MINIX)'
