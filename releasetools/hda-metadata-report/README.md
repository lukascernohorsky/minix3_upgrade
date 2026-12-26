# Offline HDA metadata report

This optional developer tool uses the existing machine-independent
[HDA metadata core](../../minix/drivers/audio/hdaudio_metadata/README.md).
It does not read hardware, files, sysctl, device nodes or private data,
change the system, or run audio. It prints the interpretation of supplied
32-bit HDA words, not observed hardware state. The examples below are
illustrative and not measurements from an ASUS Eee PC 1000H.

From the repository root, using an ordinary C99 compiler and make:

```sh
make -C releasetools/hda-metadata-report
releasetools/hda-metadata-report/hda-metadata-report pin 0x1c
releasetools/hda-metadata-report/hda-metadata-report format 0x000a0160 0x01
releasetools/hda-metadata-report/hda-metadata-report codec 0x10ec0269 0x00100203
releasetools/hda-metadata-report/hda-metadata-report group 0x01
releasetools/hda-metadata-report/hda-metadata-report widget 0x00030105
make -C releasetools/hda-metadata-report check
make -C releasetools/hda-metadata-report clean
```

The first example describes a pin that advertises output, headphone drive
and presence detection. The second reports independently advertised
44.1/48/96 kHz, 16/24-bit and PCM format metadata. The words are hex, with
optional `0x`; a value of zero means no listed advertised capabilities
in the supplied word, not that acquisition of a word succeeded.
The frontend remains responsible for obtaining the applicable words.
These results do not prove a connected jack, a route, or a supported
combination of sample rate, width and encoding.

The additional commands describe a supplied codec identity/revision,
function-group type, and widget capabilities (type, channel count, delay
code and feature bits). They are not device detection, a live topology,
an enabled route or an installed driver. Unavailable codec identity
returns a diagnostic and nonzero status.

For the existing production-header i386 and optional AMD64 core and CLI object
checks (independent of this host CLI):

```sh
HDA_UBSAN=1 sh releasetools/test_hda_metadata.sh --amd64-tree ../minix-amd64-port
```

The program is intentionally not registered in MINIX's installed command
set and does not change the distribution or the driver service lifecycle.

Display the selected converter advertisement using the independently
supplied group and widget PCM/stream words:

```sh
./hda-metadata-report converter 00030105 00020060 1 00080100 1
./hda-metadata-report converter 00004211 00020060 1 - -
```

The first selects the function group's advertised formats. The second
reports an unknown source because the widget override observation is
unavailable. The pair `- -` means unavailable; an observed zero word is
different. Non-converter widgets report unknown. These are illustrative
inputs, not hardware measurements or stream configuration.


Use `./hda-metadata-report amp 80033f3f` for illustrative gain metadata.
Bounds are quarter-decibel units relative to an advertised zero-dB
position; a single fixed level is not evidence of absolute gain.
No live device is queried or adjusted.

Use `./hda-metadata-report pin-config 90100010` to describe a supplied
Configuration Default word for a pin. Connectivity, raw location,
device, connection, color, misc and association/sequence are distinct
from capability flags in `pin`. The output is descriptive only;
it does not establish a discovered or connected jack, a route, or a
currently selected configuration.

Use `./hda-metadata-report common-format 000a0160 3 00020440 5`
to compare independently supplied advertisements. This example reports
the intersection of 48000 Hz, 16 bits and PCM. Observed disjoint lists
can be empty, whereas `- -` signifies unavailable data. Even a nonempty
intersection does not qualify a jointly supported stream format.

The optional hexadecimal index in `./hda-metadata-report amp 80033f3f 20`
reports the nominal gain of that advertised step (-124 quarter dB), or
unavailable for a fixed or out-of-range index. It does not read or set
current volume or mute state.
