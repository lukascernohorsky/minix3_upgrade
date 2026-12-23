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

For the existing production-header i386 and optional AMD64 core and CLI object
checks (independent of this host CLI):

```sh
HDA_UBSAN=1 sh releasetools/test_hda_metadata.sh --amd64-tree ../minix-amd64-port
```

The program is intentionally not registered in MINIX's installed command
set and does not change the distribution or the driver service lifecycle.
