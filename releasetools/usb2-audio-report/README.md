# Offline USB2 audio report

This optional developer tool uses the existing machine-independent
[USB2 descriptor core](../../minix/drivers/usb/usb2hcd/README.md).
It reports three fixed synthetic UAC 1.0 descriptor examples, not
measurements from an attached USB device. It reads no files, device
nodes, real audio samples or hardware data and changes no system state.

From the repository root using a standard C99 compiler and make:

```sh
make -C releasetools/usb2-audio-report
releasetools/usb2-audio-report/usb2-audio-report stereo
releasetools/usb2-audio-report/usb2-audio-report mono
releasetools/usb2-audio-report/usb2-audio-report float
make -C releasetools/usb2-audio-report check
make -C releasetools/usb2-audio-report clean
```

The profiles are illustrative: PCM stereo at 44.1/48 kHz, PCM8 mono
at 8 kHz, and IEEE_FLOAT stereo at 48–96 kHz. Only these named,
built-in descriptions are accepted; no descriptor input or stream
is opened. The format and terminal tags are interpreted by the
existing USB class core, not a duplicated parser. These descriptions
do not establish an operating mode or actual hardware capability.
The program is not installed or started with MINIX.

Optional: `./usb2-audio-report --nominal stereo` (or `mono` / `float`).
The extra lines describe nominal payload bytes per audio frame and per
second for each advertised discrete rate, or the two endpoints of a
continuous range. They are calculated from the illustrative descriptors,
not measured device throughput; transport framing is excluded and no
sample rate or mode is selected. Default profile output is unchanged.

Use `--bounds` instead to summarize the low and high nominal payload
rates. A discrete profile need not support any intermediate frequency,
and the summary is not a measurement of transport capacity.

Use `--controls` to display the fixed illustrative Feature Unit ID,
source ID and advertised mute and volume support for the master and
each logical channel control entry. For the float illustration only
the master entry is represented; this is not a channel count for the
streaming format. These descriptors are separate synthetic examples,
not a verified device topology or current mixer state. No controls
are queried or changed.
