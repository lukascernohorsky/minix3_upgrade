#!/bin/sh
set -eu
report=${1:-./usb2-camera-report}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
for profile in yuy2 nv12 mjpeg; do
    "$report" "$profile" > "$work/got"
    case "$profile" in
      yuy2|nv12) frame=640x480; default=333333; bounds="333333 - 333333"; extra="Advertised discrete intervals: 1";;
      mjpeg) frame=320x240; default=666666; bounds="333333 - 666666"; extra="Advertised continuous step (100 ns): 333333";;
    esac
    cat > "$work/want" <<EOF
Illustrative UVC profile: $profile
Advertised frame: $frame
Advertised default interval (100 ns): $default
Advertised interval bounds (100 ns): $bounds
$extra
Synthetic descriptor metadata only; not measured hardware state.
EOF
    cmp "$work/want" "$work/got"
done
"$report" --help | grep -Fx 'Usage: usb2-camera-report yuy2|nv12|mjpeg'
for args in 'unknown' 'yuy2 extra'; do
    rc=0
    "$report" $args > "$work/got" 2> "$work/err" || rc=$?
    test "$rc" -eq 2
    test ! -s "$work/got"
done
echo 'PASS: three offline camera profiles and CLI argument checks'
