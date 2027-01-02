#!/bin/sh
# Reproducible host-only static portable SDK proof for one explicit candidate.
# Does not configure MINIX, build its pkgsrc recipe, install into the base OS,
# contact a peer, or automatically switch candidates.
set -eu
[ "$#" -eq 5 ] || { echo 'usage: host-openssl-candidate.sh VERSION PREPARED_SOURCE PERL GMAKE NEW_WORKDIR' >&2; exit 2; }
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
version=$1 source=$2 perl=$3 make=$4 out=$5
case "$version" in 4.1.1|3.5.10) :;; *) exit 2;; esac
case "$perl:$make" in /*:/*) :;; *) exit 2;; esac
[ "$(uname -s):$(uname -m)" = Linux:x86_64 ] || { echo 'this host proof requires x86_64 Linux' >&2; exit 2; }
[ "$("$perl" -e 'print $^V')" = v5.44.0 ]
[ "$("$make" --version | sed -n '1p')" = 'GNU Make 4.4.1' ]
lock="$here/openssl-candidates.json"
tarsha=$(jq -er --arg ver "$version" '.candidates[$ver].measured_tar_sha256' "$lock")
[ -f "$source/openssl.tar" ] && [ ! -L "$source/openssl.tar" ] || exit 1
[ "$(sha256sum "$source/openssl.tar" | cut -d ' ' -f1)" = "$tarsha" ]
grep -qx "version=$version" "$source/OPENSSL-CANDIDATE.txt"
cmp "$source/openssl-core-smoke.c" "$here/openssl-core-smoke.c"
[ ! -e "$out" ] && [ ! -L "$out" ] || exit 1
mkdir "$out"
source=$(CDPATH= cd -- "$source" && pwd)
cd "$out"
work=$(pwd)
mkdir build prefix
prefix="$work/prefix"
tar xf "$source/openssl.tar"
cd build
PATH="$(dirname "$perl"):$(dirname "$make"):/usr/bin:/bin"
export PATH PERL="$perl"
unset PERL5LIB PERLLIB PERL5OPT OPENSSL_CONF OPENSSL_MODULES PKG_CONFIG_PATH PKG_CONFIG_LIBDIR
# Strict C99 alone would hide strdup on this host. Provide the documented
# POSIX feature namespace and native glibc extensions, not warning bypasses.
"$perl" "../openssl-$version/Configure" linux-x86_64 no-shared no-asm \
    -std=c99 -D_POSIX_C_SOURCE=200809L -D_XOPEN_SOURCE=700 -D_DEFAULT_SOURCE \
    --prefix="$prefix" --libdir=lib --openssldir="$prefix/ssl" > "$work/config.log" 2>&1
"$perl" -I. -Mconfigdata -e 'die "bad private prefix\n" unless $configdata::config{prefix} eq $ARGV[0] && $configdata::config{openssldir} eq "$ARGV[0]/ssl" && $configdata::config{libdir} eq "lib"' "$prefix"
jobs=${JOBS:-6}
case "$jobs" in 1|2|3|4|5|6|7|8) :;; *) exit 2;; esac
"$make" -j"$jobs" build_libs > "$work/build.log" 2>&1
[ -f libcrypto.a ] && [ -f libssl.a ]
"$make" install_dev > "$work/install.log" 2>&1
[ -f "$prefix/lib/libcrypto.a" ] && [ -f "$prefix/lib/libssl.a" ] && [ -f "$prefix/include/openssl/ssl.h" ]
export PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig"
[ "$(pkg-config --modversion openssl)" = "$version" ]
[ "$(pkg-config --variable=libdir openssl)" = "$prefix/lib" ]
cc -std=c99 -D_POSIX_C_SOURCE=200809L -D_XOPEN_SOURCE=700 -D_DEFAULT_SOURCE \
    -I"$prefix/include" "$source/openssl-core-smoke.c" "$prefix/lib/libssl.a" "$prefix/lib/libcrypto.a" -ldl -pthread -o core-smoke
./core-smoke "$version"
# Check the actual generated development metadata as a separate consumer.
flags=$(pkg-config --cflags --static --libs openssl)
[ -n "$flags" ]
set -- $flags
cc -std=c99 -D_POSIX_C_SOURCE=200809L -D_XOPEN_SOURCE=700 -D_DEFAULT_SOURCE \
    "$source/openssl-core-smoke.c" "$@" -o core-smoke-pc
./core-smoke-pc "$version"
for exe in core-smoke core-smoke-pc; do
    if ldd "$exe" | grep -Eq 'libssl\.so|libcrypto\.so'; then
        echo 'unexpected system TLS linkage' >&2
        exit 1
    fi
done
printf 'OPENSSL_HOST_STATIC_SDK_VERIFIED %s (not MINIX/TLS production)\n' "$version"
