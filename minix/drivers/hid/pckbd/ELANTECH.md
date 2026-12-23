# Experimental Elantech legacy PS/2 metadata

The Eee PC 1000H may have an Elantech PS/2 touchpad; the exact physical
device and firmware are not yet confirmed. This is a staged CPU-only
decoder, not an enabled driver. The existing pckbd service still uses
its normal PS/2 mouse path. No Makefile, service registration, hardware
commands, IRQ handling, or input-event routing are changed.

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

Local host fixture and real MINIX-header i386 UP/SMP object compilation:
```sh
sh releasetools/test_elantech_legacy.sh
```

Future stages: confirm physical firmware, choose the correct protocol,
design bounded frame assembly and calibration, then qualify opt-in
hardware interaction and input-event translation on the physical machine.
