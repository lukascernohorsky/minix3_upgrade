#!/bin/sh
set -eu
[ "$#" -eq 1 ] || exit 2
report=$1
for profile in old new; do
    case "$profile" in old) fw=020030;; new) fw=020830;; esac
    actual=$("$report" "$profile") || exit "$?"
    [ "$actual" = "Illustrative Elantech profile: $profile
Firmware: 0x$fw ($profile)
Calibration: x=548..1060, y=914..1426; software scale 0..65535
First: position, fingers=1, left=pressed, right=released
First raw position: 804,1170
First calibrated position: 32768,32768
Second: position, fingers=1, left=released, right=released
Second raw position: 1060,914
Second calibrated position: 65535,0
Calibrated pair difference: 32767,-32768
Button observation difference: added=0x00, removed=0x01
Synthetic observations only; not measured hardware, a motion event or physical distance." ]
done
actual=$("$report" scroll) || exit "$?"
[ "$actual" = 'Illustrative Elantech profile: scroll
Firmware: 0x020830 (new)
Calibration: x=548..1060, y=914..1426; software scale 0..65535
First: position, fingers=1, left=pressed, right=released
First raw position: 804,1170
First calibrated position: 32768,32768
Second: scroll-sample, fingers=2, left=released, right=released
Second raw position: unavailable
Second calibrated position: unavailable
Second raw scroll sample: 53
Calibrated pair difference: unavailable
Button observation difference: added=0x00, removed=0x01
Synthetic observations only; not measured hardware, a motion event or physical distance.' ]
actual=$("$report" --help) || exit "$?"
[ "$actual" = 'Usage: elantech-report old|new|scroll' ]
if "$report" other >/dev/null 2>&1; then exit 1; else [ "$?" -eq 2 ]; fi
if "$report" old extra >/dev/null 2>&1; then exit 1; else [ "$?" -eq 2 ]; fi
if "$report" >/dev/null 2>&1; then exit 1; else [ "$?" -eq 2 ]; fi
echo 'Elantech offline report CLI passed'
