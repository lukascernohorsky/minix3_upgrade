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
[ "$("$report" --help)" = 'Usage: usb2-audio-report stereo|mono|float' ]
echo 'USB2 offline audio metadata report CLI passed'
