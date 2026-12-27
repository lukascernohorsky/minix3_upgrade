# Experimental Elantech legacy PS/2 metadata

The Eee PC 1000H may have an Elantech PS/2 touchpad; the exact physical
device and firmware are not yet confirmed. This is a staged CPU-only
decoder, not an enabled driver. The existing pckbd service still uses
its normal PS/2 mouse path. This staged Elantech decoder does not change
service registration, hardware commands, IRQ handling, or input-event
routing. The independent standard three-byte relative PS/2 implementation
is in `ps2_mouse.c` and is covered by
`sh releasetools/test_pckbd_ps2.sh`; it does not select Elantech absolute
mode or constitute physical touchpad qualification.

The reference is NetBSD 11 commit
`654655e59c0a07a220db08a3e12954e2dd33b064`,
`sys/dev/pckbport/elantech.c` (revision 1.6) and
`elantechvar.h` (revision 1.2). The applicable BSD notice is retained
in elantech_legacy.c. This implementation deliberately restricts the
firmware family to 2.x, with the historical minimum minor byte 0x30.
The legacy packet profile switches at raw version 0x020800, as in the
reference. Later firmware families require separate verification.

A caller would supply already captured identification and firmware
replies and already framed six-byte observations. One contact yields
absolute coordinates, no contact yields a button observation, two
contacts yield the reference's raw scroll sample, and three contacts
are explicitly unhandled. These observations neither create MINIX
input events nor claim calibrated geometry or multitouch support.

A separate CPU-only calibration helper maps one-contact observations using
explicit caller-provided 12-bit per-axis bounds to an inclusive software scale
0..65535, rounding to nearest and preserving raw axis orientation. Only
samples inside qualified bounds are mapped; no dimensions are guessed.
No-contact, scroll and unhandled contacts do not yield a calibrated
position. This is a local MINIX normalization policy, not a NetBSD-derived
physical range or an input event; the physical Eee calibration is still
unverified.

Two independently supplied one-contact observations in the same explicit
bounds can also be compared on the calibrated software scale. Their
signed per-axis difference lies in -65535..65535; zero is a valid result.
Unavailable positions leave the output unchanged. This diagnostic pair
comparison does not imply continuity, movement, a gesture, a physical
distance, time interval or an input event.

The ordinary fixture runs on a 64-bit x86 host. The same entry point checks
real MINIX-header i386 UP/SMP ELF32 objects and numeric field widths:
```sh
sh releasetools/test_elantech_legacy.sh
```

With an independent checkout of the native amd64 port's actual target headers,
the same common C source can also be compiled for ELF64 UP/SMP:

```sh
ELANTECH_UBSAN=1 sh releasetools/test_elantech_legacy.sh --amd64-tree ../minix-amd64-port
```

Record the exact header checkout commit printed by the command. The source
and object files are built from the current Elantech checkout, not from the
other tree. The amd64 tree is read-only. Without native headers the entry
point reports that the amd64 target check was not run; a host ELF64 fixture
is not a native MINIX ELF64 object test. Neither test establishes service
linking, IPC or guest runtime. The numeric field-width checks do not define
the native structs as wire-format or IPC ABI.

Future stages: confirm physical firmware, choose the correct protocol,
design bounded frame assembly and verify raw calibration bounds, then qualify opt-in
hardware interaction and input-event translation on the physical machine.

The separate developer utility `releasetools/elantech-report` describes
three fixed illustrative old/new/scroll observation profiles using the
same core. It reports raw/calibrated positions and the difference
between independently supplied positions when available, not motion
events or a physical calibration. The component test checks exact
console output on the host and compiles/partially links target ELF32
and ELF64 objects in UP/SMP modes when both header trees are available.
No PS/2 device or input service is accessed.

The offline pair report also compares observed left/right button flags
independently of coordinates. Added/removed bits describe only the supplied
snapshots, not timed presses, releases, or input events. Sixteen ordinary
button-pair combinations are tested.
