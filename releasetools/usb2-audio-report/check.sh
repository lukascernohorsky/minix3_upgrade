#!/bin/sh
set -eu
[ "$#" -eq 1 ] || exit 2
report=$1
expected='Illustrative UAC 1.0 profile: stereo
Advertised encoding: PCM
Advertised terminal ID: 2
Advertised delay (frames): 1
Advertised channels: 2
Advertised subframe bytes: 2
Advertised sample resolution (bits): 16
Advertised discrete frequencies (Hz): 44100 48000
Synthetic descriptor metadata only; not measured hardware state.'
[ "$("$report" stereo)" = "$expected" ]
prefix=$(printf '%s\n' "$expected" | sed '$d')
[ "$("$report" --nominal stereo)" = "$prefix
Nominal payload at advertised rate: 44100 Hz, 4 bytes/frame, 176400 bytes/s
Nominal payload at advertised rate: 48000 Hz, 4 bytes/frame, 192000 bytes/s
Synthetic descriptor metadata only; not measured hardware state." ]
[ "$("$report" --bounds stereo)" = "$prefix
Nominal payload bounds: 4 bytes/frame, 176400 - 192000 bytes/s
Synthetic descriptor metadata only; not measured hardware state." ]
expected='Illustrative UAC 1.0 profile: mono
Advertised encoding: PCM8
Advertised terminal ID: 3
Advertised delay (frames): 1
Advertised channels: 1
Advertised subframe bytes: 1
Advertised sample resolution (bits): 8
Advertised discrete frequencies (Hz): 8000
Synthetic descriptor metadata only; not measured hardware state.'
[ "$("$report" mono)" = "$expected" ]
prefix=$(printf '%s\n' "$expected" | sed '$d')
[ "$("$report" --nominal mono)" = "$prefix
Nominal payload at advertised rate: 8000 Hz, 1 bytes/frame, 8000 bytes/s
Synthetic descriptor metadata only; not measured hardware state." ]
[ "$("$report" --bounds mono)" = "$prefix
Nominal payload bounds: 1 bytes/frame, 8000 - 8000 bytes/s
Synthetic descriptor metadata only; not measured hardware state." ]
expected='Illustrative UAC 1.0 profile: float
Advertised encoding: IEEE_FLOAT
Advertised terminal ID: 4
Advertised delay (frames): 2
Advertised channels: 2
Advertised subframe bytes: 4
Advertised sample resolution (bits): 32
Advertised continuous frequency range (Hz): 48000 - 96000
Synthetic descriptor metadata only; not measured hardware state.'
[ "$("$report" float)" = "$expected" ]
prefix=$(printf '%s\n' "$expected" | sed '$d')
[ "$("$report" --nominal float)" = "$prefix
Nominal payload at continuous lower endpoint: 48000 Hz, 8 bytes/frame, 384000 bytes/s
Nominal payload at continuous upper endpoint: 96000 Hz, 8 bytes/frame, 768000 bytes/s
Synthetic descriptor metadata only; not measured hardware state." ]
[ "$("$report" --bounds float)" = "$prefix
Nominal payload bounds: 8 bytes/frame, 384000 - 768000 bytes/s
Synthetic descriptor metadata only; not measured hardware state." ]
[ "$("$report" --help)" = 'Usage: usb2-audio-report [--nominal|--bounds] stereo|mono|float' ]
if "$report" --nominal unknown >/dev/null 2>&1; then
    exit 1
else
    [ "$?" -eq 2 ]
fi
if "$report" --invalid stereo >/dev/null 2>&1; then
    exit 1
else
    [ "$?" -eq 2 ]
fi
echo 'USB2 offline audio metadata report CLI passed'
