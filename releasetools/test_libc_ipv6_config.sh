#!/bin/sh
# Validate the actual libc Makefile's feature selection, not an isolated copy.
# No network or guest is used. Runtime IPv6 is tested by the QEMU probe.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$root"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir "$work/nb" "$work/obj"
sh releasetools/bootstrap_nbmake.sh "$work/nb"
nbmake=$work/nb/nbmake
query()
{
    MAKEOBJDIR="$work/obj" MAKESYSPATH="$root/share/mk" \
        "$nbmake" -m "$root/share/mk" -C "$root/lib/libc" \
        MACHINE=i386 MACHINE_ARCH=i386 NETBSDSRCDIR="$root" \
        _SRC_TOP_OBJ_="$work/obj" MAKECONF=/dev/null USETOOLS=no MKUNPRIVED=yes \
        CC="${CC:-cc}" ACTIVE_CC=gcc "$@" \
        -V '${CPPFLAGS:M-DINET6}' -V '${SRCS:Minet6_scopeid.c}'
}
# Enabling source files alone used to leave getaddrinfo's IPv6 cases unbuilt.
printf '%s\n' '-DINET6' inet6_scopeid.c > "$work/enabled"
printf '\n\n' > "$work/disabled"
query > "$work/default"
cmp "$work/enabled" "$work/default"
query USE_INET6=yes > "$work/yes"
cmp "$work/enabled" "$work/yes"
query USE_INET6=no > "$work/no"
cmp "$work/disabled" "$work/no"
query MKINET6=no > "$work/mkno"
cmp "$work/disabled" "$work/mkno"
echo 'PASS: actual MINIX libc IPv6 resolver compiler flag and source inventory (default, enabled, disabled, MKINET6=no)'
