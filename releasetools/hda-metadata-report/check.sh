#!/bin/sh
set -eu
[ "$#" -eq 1 ] || exit 2
report=$1
expected='Pin advertised capabilities:
  impedance-sensing: no
  trigger-required: no
  presence-detection: yes
  headphone-drive: yes
  output: yes
  input: no
  balanced-I/O: no
  HDMI: no
  EAPD: no
  DisplayPort: no
  high-bit-rate: no
  VRef raw bitmap: 0x00
Offline supplied values only; not measured hardware state.'
[ "$("$report" pin 0x1c)" = "$expected" ]
[ "$("$report" pin 1C)" = "$expected" ]
[ "$("$report" pin 0X1C)" = "$expected" ]
expected='Advertised sample rates (Hz): 44100 48000 96000
Advertised sample widths (bits): 16 24
Advertised stream formats: PCM
Offline supplied values only; not measured hardware state.'
[ "$("$report" format 000a0160 01)" = "$expected" ]
expected='Advertised sample rates (Hz): none
Advertised sample widths (bits): none
Advertised stream formats: none
Offline supplied values only; not measured hardware state.'
[ "$("$report" format 0 0)" = "$expected" ]
"$report" pin 2424 | grep -Fx '  VRef raw bitmap: 0x24'
"$report" pin 09010080 | grep -Fx '  DisplayPort: yes'
"$report" format 00100800 02 | grep -Fx 'Advertised sample rates (Hz): 384000'
# The lexical contract rejects accidental decimal signs, empty values and
# values wider than one supplied 32-bit word.
for word in '' 0x -1 +1 '1 ' ' 1' 123456789 0x123456789 12g; do
    if "$report" pin "$word" >/dev/null 2>&1; then
        echo "accepted invalid word: $word" >&2
        exit 1
    fi
done
if "$report" format 0 x >/dev/null 2>&1 ||
    "$report" pin 0 0 >/dev/null 2>&1 ||
    "$report" unknown 0 >/dev/null 2>&1; then
    echo "accepted invalid arguments" >&2
    exit 1
fi
echo 'HDA offline metadata report CLI passed'
