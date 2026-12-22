# Native x86 USB 2.0: stage 1 — attach, inspect and reset

This experimental RS service is installed in i386 releases as
`/service/usb2hcd`. It is not started by boot scripts, does not create device
nodes, and does not replace the ARM USB service. Its PCI ACL targets Intel
ICH7 (the expected ASUS Eee PC 1000H controllers), ICH9 and PIIX controllers
for QEMU. The actual physical computer's PCI IDs remain to be confirmed.

Stage 1 talks to the real host controller: it reserves an allowed PCI
function, validates the PCI class, raw BAR and resource extent, maps the
EHCI MMIO registers or accesses UHCI I/O ports, and reports root port
connection/enable state. The default service argument performs inspection
only, without register writes. An explicit `reset=1` argument requests EHCI
ownership (with bounded BIOS handoff), disables controller interrupts and
quiesces schedules, disables PCI bus mastering, and checks host reset and
halted state. EHCI is handled before companion UHCI; a failed EHCI handoff
leaves UHCI companions alone. Shutdown/restart does not start DMA, and SEF
restart is inspection-only. The service intentionally leaves hardware halted.

**Do not run the reset mode on a system using USB keyboard, storage or other
essential USB devices.** This is a laboratory qualification mode; USB cannot
be used after controller reset until a complete native HCD is developed.
It is not a native USB root driver and cannot enumerate or transfer USB
devices. No DMA queue, IRQ handler, device enumeration, UHCI/EHCI companion
routing, hub/USB storage data plane or HID transport is enabled.

## Current tests

From the repository root:

```sh
sh releasetools/test_usb2hcd.sh
```

This compiles the production controller logic using a register fixture backend
to exercise its bounds, read-only path, ownership refusal, halt/reset
timeouts and DMA-master disable checks. It is not a hardware claim.

For actual runtime qualification, build a **new** BIOS HDD image containing
the service and boot it in QEMU from IDE; USB must not be the boot medium.
For example (the image is unmodified by guest writes with `-snapshot`):

```sh
qemu-system-i386 -machine pc -cpu n270 -m 2048 -smp 1 \
  -snapshot -drive file=minix_x86.img,format=raw,if=ide \
  -device ich9-usb-ehci1,id=ehci \
  -device ich9-usb-uhci1,masterbus=ehci.0,firstport=0 \
  -device usb-tablet,bus=ehci.0,port=1 -nic none -boot c
```

Use the **PS/2 console keyboard** and log in as root. The optional virtual
USB tablet can provide a connected root port, but it is not operational in
MINIX at this stage. Require both types so a QEMU command missing either
controller cannot satisfy the test:

```sh
minix-service up /service/usb2hcd -config /etc/system.conf.d/usb2hcd -args 'require=both'
minix-service down usb2hcd
minix-service up /service/usb2hcd -config /etc/system.conf.d/usb2hcd -args 'require=both reset=1'
minix-service down usb2hcd
```

Stop if either startup returns an error. Verify that both EHCI and UHCI were
reported and the reset summary shows `failures=0` plus halt status for every
controller. Record PCI IDs, root port masks, IRQ numbers, QEMU version and
image revision. This runtime qualification has not yet been performed;
physical Eee testing remains inspection-only until ownership/reset works in
emulation. Do not select USB as a native boot root on the basis of this test.

## Next stages

Allocate DMA-safe empty frame lists and queue heads with explicit ownership,
then test bounded schedule start/stop and shared IRQ handling and verify one
control transfer in QEMU. Integrate USB enumeration, companion topology,
hubs and MINIX's existing mass-storage/HID services only after these gates.
Use RS-aware cleanup and recovery, preserving the existing ARM stack.

The register definitions and handoff approach reference NetBSD revision
`654655e59c0a07a220db08a3e12954e2dd33b064`, files
`sys/dev/usb/ehcireg.h`, `sys/dev/usb/uhcireg.h`,
`sys/dev/pci/ehci_pci.c` and `sys/dev/pci/uhci_pci.c`. See `usb2.c` for
the upstream license. The code uses MINIX PCI, VM, I/O and RS interfaces.
