#!/bin/sh
set -eu
[ "$#" -eq 1 ]
exe=$1
check()
{
    out=$("$exe" "$1")
    printf '%s\n' "$out" | grep -Fx "Profile: $1"
    printf '%s\n' "$out" | grep -Fx 'Reference PCI: 8086:27ae (generation 3)'
    printf '%s\n' "$out" | grep -Fx "$2"
    printf '%s\n' "$out" | grep -Fx "$3"
    printf '%s\n' "$out" | grep -Fx "Visible bytes: $4"
    printf '%s\n' "$out" | grep -Fx "Storage bytes: $5"
    printf '%s\n' "$out" | grep -Fx "Illustrative centered 320x240 region: $6 pixel bytes, $7 row bytes"
    printf '%s\n' "$out" | grep -Fx "Region byte extent [start,end): [$8,$9)"
    printf '%s\n' "$out" | grep -Fx 'Synthetic display metadata only; not measured hardware or a supported mode.'
}
check eee-rgb565 'Geometry: 1024x600, 16 bpp, stride 2048' 'Masks: R=0000f800 G=000007e0 B=0000001f unused=00000000' 1228800 1228800 153600 640 369344 859456
check eee-xrgb8888 'Geometry: 1024x600, 32 bpp, stride 4096' 'Masks: R=00ff0000 G=0000ff00 B=000000ff unused=ff000000' 2457600 2457600 307200 1280 738688 1718912
check wide-xrgb8888 'Geometry: 1366x768, 32 bpp, stride 5504' 'Masks: R=00ff0000 G=0000ff00 B=000000ff unused=ff000000' 4196352 4227072 307200 1280 1455148 2771884
out=$("$exe" --help)
printf "%s\n" "$out" | grep -F 'Usage: gma945-report'
rc=0
"$exe" unknown >/dev/null 2>&1 || rc=$?
test "$rc" -eq 2
rc=0
"$exe" eee-rgb565 extra >/dev/null 2>&1 || rc=$?
test "$rc" -eq 2
echo 'PASS: three synthetic GMA945 display profiles and CLI arguments'
