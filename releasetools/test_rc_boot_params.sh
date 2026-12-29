#!/bin/sh
# Exercise the exact ordinary startup lookup; do not execute guest startup
# scripts or touch any actual device or host /etc.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM
sh -n "$root/etc/rc.minix"
awk '$0=="read_boot_param()" {active=1; found++}
active {print}
active && $0=="}" {active=0; done++}
END {if (found!=1 || done!=1 || active) exit 1}' "$root/etc/rc.minix" > "$tmp/helper"
. "$tmp/helper"
sysenv()
{
    [ "$#" -eq 1 ] && [ "$1" = bootramdisk ] || return 99
    printf '%s' "$fixture_value"
    return "$fixture_status"
}
check()
{
    fixture_status=$1
    fixture_value=$2
    expected_status=$3
    expected_present=$4
    expected_value=$5
    boot_param_present=stale
    boot_param_value=stale
    result=0
    read_boot_param bootramdisk 2>"$tmp/error" || result=$?
    [ "$result" = "$expected_status" ] &&
        [ "$boot_param_present" = "$expected_present" ] &&
        [ "$boot_param_value" = "$expected_value" ] || exit 1
    if [ "$result" -eq 0 ]; then
        [ ! -s "$tmp/error" ] || exit 1
    else
        grep -Fq 'cannot read boot parameter bootramdisk' "$tmp/error"
    fi
}
check 0 1 0 yes 1
check 0 '' 0 yes ''
check 2 '' 0 no ''
check 2 stale 0 no ''
check 1 '' 1 no ''
check 1 partial 1 no ''
check 3 partial 1 no ''
check 127 '' 1 no ''
# Present/absent cases must stay distinct. Never choose the legacy
# ramdisk unmount branch after a failed lookup.
grep -Fq 'read_boot_param bootramdisk || exit 1' "$root/etc/rc.minix"
grep -Fq 'bootramdisk_present=$boot_param_present' "$root/etc/rc.minix"
grep -Fq 'if [ "$bootramdisk_present" = no ]' "$root/etc/rc.minix"
echo 'PASS: 8 exact startup boot-parameter status/value cases, no device access'
