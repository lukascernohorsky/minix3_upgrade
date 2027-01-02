#!/bin/sh
# Actual compiler and cross-binutils qualification, not a release build.
# The same compiler must produce ELF32/ELF64 and the native archive tests
# must independently check both IPC profiles. Never download or reuse objects.
set -eu
umask 077
[ "$#" -eq 2 ] || { echo "usage: $0 NEW_EXTERNAL_OUTPUT JOBS" >&2; exit 2; }
fail() { echo "AMD64 toolchain: $*" >&2; exit 2; }
out=$1; jobs=$2
case "$jobs" in ''|*[!0-9]*) fail "invalid job count";; esac
[ "$jobs" -gt 0 ] || fail "invalid job count"
case "$out" in /*) ;; *) fail "absolute output required";; esac
base=$(basename "$out")
case "$base" in /|.|..|"") fail "ambiguous output path";; esac
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd -P)
parent=$(CDPATH= cd -- "$(dirname "$out")" && pwd -P) || fail "output parent must exist"
out="${parent%/}/$base"
case "$out" in "$root"|"$root/"*) fail "choose output outside source tree";; esac
[ ! -e "$out" ] && [ ! -L "$out" ] || fail "output already exists"
case "$(uname -s)" in
FreeBSD)
    case "$(uname -r)" in
    15.2-RELEASE*|15.[3-9]-RELEASE*|1[6-9].*-RELEASE*) ;;
    *) fail "FreeBSD 15.2-RELEASE or later required";;
    esac;;
esac
case "$(uname -m)" in x86_64|amd64) ;; *) fail "x86_64 build host required";; esac
archive=${MINIX_BINUTILS_ARCHIVE:-}
case "$archive" in /*) ;; *) fail "set MINIX_BINUTILS_ARCHIVE to the verified local tarball";; esac
[ -f "$archive" ] && [ ! -L "$archive" ] || fail "binutils archive missing or not a regular file"
want=fe914e56fed7a9ec2eb45274b1f2e14b0d8b4f41906a5194eac6883cfe5c1097
if command -v sha256sum >/dev/null 2>&1; then
    actual=$(sha256sum "$archive"); actual=${actual%% *}
elif command -v sha256 >/dev/null 2>&1; then
    actual=$(sha256 -q "$archive")
else
    fail "sha256sum or sha256 required"
fi
[ "$actual" = "$want" ] || fail "binutils archive SHA-256 mismatch"
# Do not inherit host or unrelated release build state.
unset MAKEFLAGS MAKEOBJDIR MAKEOBJDIRPREFIX MACHINE MACHINE_ARCH TOOLDIR USETOOLS BUILDID MINIX_IPC_PAYLOAD MINIX_EXPECTED_IPC_PAYLOAD X86_IPC_PAYLOAD X86_TARGET_CLANG X86_NATIVE_NBMAKE_ARCHIVES X86_HOST_CLANG_PREFLIGHT X86_BINUTILS32 X86_BINUTILS64
export LC_ALL=C JOBS="$jobs"
if [ "$(uname -s)" = FreeBSD ] && [ -z "${MAKE:-}" ]; then
    MAKE=gmake; export MAKE
fi
cd "$root"
mkdir "$out"
mkdir "$out/nbmake"
sh releasetools/bootstrap_nbmake.sh "$out/nbmake"
for bits in 32 64; do
    sh releasetools/build_x86_minix_binutils.sh "$bits" "$archive" "$out/binutils$bits"
done
X86_BINUTILS32="$out/binutils32/build" X86_BINUTILS64="$out/binutils64/build" \
    sh releasetools/test_x86_minix_clang_host.sh "$out/nbmake/nbmake" "$out/clang" full
echo "PASS: actual MINIX cross-toolchain and production archive qualification (not a release)"
