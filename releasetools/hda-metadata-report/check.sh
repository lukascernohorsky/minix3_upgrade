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
expected='Codec identity: 0x10ec:0x0269
Codec specification: 1.0
Codec revision: 2; stepping: 3
Offline supplied values only; not measured hardware state.'
[ "$("$report" codec 10ec0269 00100203)" = "$expected" ]
[ "$("$report" group 1)" = 'Function group: audio (raw type 0x01)
Offline supplied values only; not measured hardware state.' ]
[ "$("$report" group 2)" = 'Function group: vendor/modem (raw type 0x02)
Offline supplied values only; not measured hardware state.' ]
[ "$("$report" group 3)" = 'Function group: unknown (raw type 0x03)
Offline supplied values only; not measured hardware state.' ]
[ "$("$report" widget 00030105)" = 'Widget kind: output (raw type 0x00)
Advertised channels: 2
Advertised delay code: 3
Advertised widget features: 0x0104
Offline supplied values only; not measured hardware state.' ]
[ "$("$report" widget 00004211)" = 'Widget kind: output (raw type 0x00)
Advertised channels: 6
Advertised delay code: 0
Advertised widget features: 0x0210
Offline supplied values only; not measured hardware state.' ]
"$report" widget 00f00000 | grep -Fx 'Widget kind: vendor (raw type 0x0f)'
"$report" widget 00800000 | grep -Fx 'Widget kind: unknown (raw type 0x08)'
if output=$("$report" codec 0 00100203 2>/dev/null); then
    exit 1
else
    [ "$?" -eq 1 ]
    [ -z "$output" ]
fi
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
    "$report" codec 10ec0269 >/dev/null 2>&1 ||
    "$report" group x >/dev/null 2>&1 ||
    "$report" widget 0 extra >/dev/null 2>&1 ||
    "$report" unknown 0 >/dev/null 2>&1; then
    echo "accepted invalid arguments" >&2
    exit 1
fi
# The converter's selected observation is distinct from any fallback.
expected='Converter format source: function-group
Advertised sample rates (Hz): 44100 48000
Advertised sample widths (bits): 16
Advertised stream formats: PCM
Offline supplied values only; not measured hardware state.'
[ "$("$report" converter 00030105 00020060 1 00080100 1)" = "$expected" ]
expected='Converter format source: widget
Advertised sample rates (Hz): 96000
Advertised sample widths (bits): 24
Advertised stream formats: PCM
Offline supplied values only; not measured hardware state.'
[ "$("$report" converter 00004211 00020060 1 00080100 1)" = "$expected" ]
[ "$("$report" converter 00100011 - - 00080100 1)" = "$expected" ]
expected='Converter format source: unknown
Offline supplied values only; not measured hardware state.'
[ "$("$report" converter 00004211 00020060 1 - -)" = "$expected" ]
[ "$("$report" converter 00030105 - - 00080100 1)" = "$expected" ]
[ "$("$report" converter 00400000 00020060 1 00080100 1)" = "$expected" ]
expected='Converter format source: function-group
Advertised sample rates (Hz): none
Advertised sample widths (bits): none
Advertised stream formats: none
Offline supplied values only; not measured hardware state.'
[ "$("$report" converter 00030105 0 0 - -)" = "$expected" ]
if "$report" converter 00030105 - 1 00080100 1 >/dev/null 2>&1; then
    exit 1
else
    [ "$?" -eq 2 ]
fi
if "$report" converter 00030105 0 0 - >/dev/null 2>&1; then
    exit 1
else
    [ "$?" -eq 2 ]
fi
expected='Amplifier advertised levels: 64
Advertised step (quarter dB): 4
Advertised zero-dB offset: 63
Advertised mute capability: yes
Nominal gain bounds (quarter dB): -252 - 0
Offline supplied values only; not measured hardware state.'
[ "$("$report" amp 80033f3f)" = "$expected" ]
expected='Amplifier advertised levels: 1
Advertised step (quarter dB): 1
Advertised zero-dB offset: 0
Advertised mute capability: no
Nominal gain bounds: unavailable (fixed gain)
Offline supplied values only; not measured hardware state.'
[ "$("$report" amp 0)" = "$expected" ]
expected='Pin default connectivity: fixed
Pin default location: 0x10
Pin default device: 0x1
Pin default connection type: 0x0
Pin default color: 0x0
Pin default misc: 0x0
Pin default association: 1; sequence: 0
Offline supplied values only; not measured hardware state.'
[ "$("$report" pin-config 90100010)" = "$expected" ]
expected='Pin default connectivity: jack
Pin default location: 0x02
Pin default device: 0x2
Pin default connection type: 0x1
Pin default color: 0x4
Pin default misc: 0x0
Pin default association: 2; sequence: 1
Offline supplied values only; not measured hardware state.'
[ "$("$report" pin-config 02214021)" = "$expected" ]
"$report" pin-config 40000000 | grep -Fx "Pin default connectivity: none"
"$report" pin-config c0000000 | grep -Fx "Pin default connectivity: both"
if "$report" pin-config 0 0 >/dev/null 2>&1; then exit 1; fi

[ "$("$report" common-format 000a0160 3 00020440 5)" = 'Common format advertisement: observed intersection
Advertised sample rates (Hz): 48000
Advertised sample widths (bits): 16
Advertised stream formats: PCM
Offline supplied values only; not measured hardware state.' ]
[ "$("$report" common-format 000a0160 3 0 0)" = 'Common format advertisement: observed intersection
Advertised sample rates (Hz): none
Advertised sample widths (bits): none
Advertised stream formats: none
Offline supplied values only; not measured hardware state.' ]
[ "$("$report" common-format - - 00020440 5)" = 'Common format advertisement: unknown
Offline supplied values only; not measured hardware state.' ]
if "$report" common-format - 0 00020440 5 >/dev/null 2>&1; then
    exit 1
else
    [ "$?" -eq 2 ]
fi

echo 'HDA offline metadata report CLI passed'
"$report" amp 80033f3f 20 | grep -Fx 'Queried advertised index 0x20: -124 quarter dB'
"$report" amp 80033f3f 3f | grep -Fx 'Queried advertised index 0x3f: 0 quarter dB'
"$report" amp 00030f07 f | grep -Fx 'Queried advertised index 0xf: 32 quarter dB'
"$report" amp 007f7f40 7f | grep -Fx 'Queried advertised index 0x7f: 8064 quarter dB'
"$report" amp 80033f3f 40 | grep -Fx 'Queried advertised index 0x40: unavailable'
"$report" amp 0 0 | grep -Fx 'Queried advertised index 0x0: unavailable'
