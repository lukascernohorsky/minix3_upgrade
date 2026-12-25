#!/bin/sh
# Experimental host cross build; i386 target only. No image or VM boot.
set -eu
cd "$(dirname "$0")/.."
usage() { echo "usage: $0 freebsd|debian preflight|bootstrap|tools|release" >&2; }
[ "$#" -eq 2 ] || { usage; exit 2; }
host=$1
mode=$2
case "$mode" in preflight|bootstrap|tools|release) :;; *) usage; exit 2;; esac
[ "$(id -u)" -ne 0 ] || { echo 'Run the build as a regular user.' >&2; exit 2; }
export LC_ALL=C TZ=UTC
case "$host" in
freebsd)
    [ "$(uname -s)" = FreeBSD ] && [ "$(uname -m)" = amd64 ] ||
        { echo 'This entry point requires an amd64 FreeBSD host.' >&2; exit 2; }
    root=${MINIX_FREEBSD_WORK_ROOT:-"$PWD/.."}
    sh releasetools/check_freebsd_release.sh "$(freebsd-version -r)" "$(freebsd-version -u)"
    ;;
debian)
    [ "$(uname -s)" = Linux ] && [ "$(uname -m)" = x86_64 ] &&
        [ -r /etc/os-release ] ||
        { echo 'This entry point requires an amd64 Debian 13 host.' >&2; exit 2; }
    . /etc/os-release
    [ "${ID:-}" = debian ] && [ "${VERSION_ID:-}" = 13 ] &&
        [ "$(dpkg --print-architecture)" = amd64 ] ||
        { echo 'This entry point requires an amd64 Debian 13 userspace.' >&2; exit 2; }
    root=${MINIX_DEBIAN_WORK_ROOT:-"$PWD/.."}
    cat /etc/os-release
    dpkg-query -W gcc g++ binutils libc6-dev || echo "Host compiler package metadata unavailable; see cc version below."
    ;;
*) usage; exit 2;;
esac
if command -v git >/dev/null 2>&1 && [ -e .git ]; then git rev-parse HEAD; fi
[ -d "$root" ] && [ -w "$root" ] || { echo 'Build output directory is not writable.' >&2; exit 2; }
df -h . "$root"
work=$(mktemp -d "$root/.minix-$host-build.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
# Test the default native host compilers before expensive cross builds.
# This stage tests the host userspace and executable temporary filesystem.
need_command()
{
    command -v "$1" >/dev/null 2>&1 ||
        { printf 'Missing host command for %s: %s\n' "$mode" "$1" >&2; exit 2; }
}
for tool in cc readelf; do need_command "$tool"; done
cc --version
if [ "$mode" != bootstrap ]; then
    need_command c++
    c++ --version
fi
if [ "$mode" = release ]; then
    for tool in curl patch tar; do need_command "$tool"; done
    case "$host" in freebsd) need_command sha256;; debian) need_command sha256sum;; esac
fi
check_host_elf64()
{
    readelf -h "$1" > "$work/native-header"
    grep -Eq 'Class:[[:space:]]+ELF64' "$work/native-header"
}
sh build.sh --shelltest
cat > "$work/host-c.c" <<'EOF'
#include <stdio.h>
int main(void)
{
    if (sizeof(void *) != 8)
        return 1;
    puts("MINIX_HOST_NATIVE_C_OK");
    return 0;
}
EOF
cc -std=c99 -Wall -Wextra -Werror "$work/host-c.c" -o "$work/host-c"
check_host_elf64 "$work/host-c"
[ "$("$work/host-c")" = MINIX_HOST_NATIVE_C_OK ]
if [ "$mode" != bootstrap ]; then
    cat > "$work/host-cxx.cc" <<'EOF'
#include <iostream>
#include <vector>
int main()
{
    std::vector<int> values(2, 21);
    if (sizeof(void *) != 8 || values[0] + values[1] != 42)
        return 1;
    std::cout << "MINIX_HOST_NATIVE_CXX_OK\n";
    return 0;
}
EOF
    c++ -std=c++11 -Wall -Wextra -Werror "$work/host-cxx.cc" -o "$work/host-cxx"
    check_host_elf64 "$work/host-cxx"
    [ "$("$work/host-cxx")" = MINIX_HOST_NATIVE_CXX_OK ]
fi
printf 'PASS: %s native prerequisites for %s (not MINIX target build)\n' "$host" "$mode"
[ "$mode" != preflight ] || exit 0
host_build()
{
    sh build.sh -m i386 -a i386 -U -u -j 2 \
        -O "$work/obj" -T "$work/tools" -D "$work/dest" -R "$work/release" \
        -V USE_JEMALLOC=no -V HAVE_GOLD=no "$@"
}
check_elf32()
{
    test -s "$1"
    readelf -h "$1" > "$work/elf-header"
    cat "$work/elf-header"
    grep -Eq 'Class:[[:space:]]+ELF32' "$work/elf-header"
    grep -Eq 'Machine:.*80386' "$work/elf-header"
}
host_build makewrapper
nbmake="$work/tools/bin/nbmake"
wrapper="$work/tools/bin/nbmake-i386"
test -x "$nbmake"; test -x "$wrapper"
check_host_elf64 "$nbmake"
"$nbmake" -r -f /dev/null -V .MAKE.VERSION
[ "$("$wrapper" -V MACHINE)" = i386 ]
[ "$("$wrapper" -V MACHINE_ARCH)" = i386 ]
printf 'all:\n\t@echo MINIX_HOST_NBMAKE_OK\n' > "$work/smoke.mk"
[ "$("$nbmake" -r -f "$work/smoke.mk" all)" = MINIX_HOST_NBMAKE_OK ]
echo "PASS: native $host nbmake bootstrap and i386 wrapper"
[ "$mode" != bootstrap ] || exit 0
host_build tools
for tool in i586-elf32-minix-clang i586-elf32-minix-addr2line nbcksum nbmkfs.mfs nbpartition nbinstallboot; do
    test -x "$work/tools/bin/$tool"
done
"$work/tools/bin/i586-elf32-minix-clang" --version
"$work/tools/bin/i586-elf32-minix-addr2line" --version
printf '%s\n' 'int minix_host_probe(void) { return 1; }' > "$work/probe.c"
"$work/tools/bin/i586-elf32-minix-clang" -ffreestanding -c "$work/probe.c" -o "$work/probe.o"
check_elf32 "$work/probe.o"
echo "PASS: $host-hosted i386 cross tools and target ELF32 compilation"
[ "$mode" != tools ] || exit 0
# Same source preparation as reference Ubuntu release, using native SHA-256.
sh external/gpl3/binutils/fetch.sh
if [ ! -d gnu/dist/texinfo ]; then
    archive=gnu/dist/texinfo-4.8.tar.bz2
    if [ ! -f "$archive" ]; then
        curl --fail --silent --show-error --location --retry 3 \
            https://ftp.gnu.org/gnu/texinfo/texinfo-4.8.tar.bz2 -o "$work/texinfo-4.8.tar.bz2"
        mv "$work/texinfo-4.8.tar.bz2" "$archive"
    fi
    case "$host" in
    freebsd) checksum=$(sha256 -q "$archive");;
    debian) checksum=$(sha256sum "$archive"); checksum=${checksum%% *};;
    esac
    [ "$checksum" = f6bb61fb9c1d6a65523c786a4a74ab61e455420469e09a86929f2d403d9a21bb ]
    sh gnu/dist/fetch.sh
fi
for source in info/makedoc.c lib/xexit.c lib/xmalloc.c lib/xstrdup.c; do test -s "gnu/dist/texinfo/$source"; done
host_build -V CONFIG_SMP=yes -V CONFIG_MAX_CPUS=8 release
check_elf32 "$work/obj/minix/kernel/kernel"
check_elf32 "$work/dest/bin/sh"
test -s "$work/release/i386/binary/sets/minix-base.tgz"
test -s "$work/release/i386/binary/sets/minix-kernel.tgz"
find "$work/release/i386/binary/sets" -type f -name '*.tgz' -print > "$work/sets"
test -s "$work/sets"
cat "$work/sets"
echo "PASS: $host-hosted i386 release kernel/userland and packaged sets (not boot-tested)"
