# M10: native USB on i386, NetBSD driver port and acceptance plan

**English** | [Čeština](NATIVE-USB-M10.cs.md)

## Historical starting point

At MINIX commit `6af8c58f98307fc1b381f20e5032209c0ca05d55` the unified USB installer boots its RAM-root through UEFI. That is not native USB disk access after ExitBootServices. `minix/drivers/usb/usbd/base/i386/xhci_ring.h` has host ring fixtures; it is not a complete controller driver. `minix/drivers/usb/Makefile` and `minix/drivers/usb/usbd/Makefile` enable USBD only on earm. `minix/drivers/storage/ramdisk/rc` starts IDE, SATA or VirtIO, not USB; `etc/usr/rc` starts existing USBD on selected ARM boards. The existing `usb_storage` client and its host arithmetic fixtures do not establish native x86 enumeration or native root boot. Native USB and USB HID are NOT yet verified.

## Current qualification boundary

[CI #109](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51661558606) verifies the UEFI and separate Legacy BIOS RAM-root
USB installers in QEMU, not native USB storage or HID after boot.
Development has added the opt-in [EHCI/UHCI USB2 service and portable
metadata core](../../minix/drivers/usb/usb2hcd/README.md), with host
fixtures and target object/link checks. Newer descriptor and reporting
work on development branches, including declared hub characteristics
and configuration power metadata, is not qualified merely by #109.
Physical Eee PC USB and complete native USB guest support remain open.

## M10a: executable native-storage acceptance

The manual **MINIX M10 native USB root (experimental)** workflow requires a successful end-to-end source run of the exact checked-out commit. It verifies the real prebuilt `minix_x86_uefi.img` against the published raw checksum. The `--usb-root --storage-only` guest probe attaches only a snapshot-backed USB mass-storage disk via QEMU xHCI. There is no SATA, IDE disk, optical disk, installer RAM-root or alternate boot payload. The guest must show MFS root p0, /usr p1 and /home p2 on the same underlying disk, reject the bootramdisk parameter entirely, and perform synced create/rename/read/delete operations on all three filesystems. It hashes the base image after the guest exits. This checks native filesystem I/O, not crash durability. No failure is treated as success. The lane is not an automatic release gate while the needed driver is absent, and a passing host fixture does not establish guest or physical-hardware support.

## M10b: import and adapt NetBSD USB controller logic

Reference source inventory: [NetBSD/src, netbsd-11 commit 654655e59c0a07a220db08a3e12954e2dd33b064](https://github.com/NetBSD/src/tree/654655e59c0a07a220db08a3e12954e2dd33b064); the source paths below were verified upstream, not present in the pinned MINIX tree. Before importing, retain per-file upstream copyright/license/disclaimers and record this immutable source revision and local changes in the import manifest.

- PCI/controller: [xhci_pci.c](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/pci/xhci_pci.c), [xhci.c](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/usb/xhci.c), [xhcireg.h](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/usb/xhcireg.h), [xhcivar.h](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/usb/xhcivar.h).
- Bus, enumeration and requests: `sys/dev/usb/usb.c`, `usbdi.c`, `usb_subr.c`, `usbroothub.c`, `uhub.c` in the same pinned upstream tree.
- Storage: [umass.c](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/usb/umass.c).
- Input and descriptors: [ukbd.c](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/usb/ukbd.c), `sys/dev/usb/uhidev.c`, `ums.c`, `uhid.c`, `sys/dev/hid/hid.c` in the same pinned tree.

Port register definitions and controller/protocol state-machine logic incrementally, not the NetBSD monolithic kernel driver framework. The i386 controller remains a separate MINIX userspace service: use MINIX PCI reservation/BAR mapping; bounded, aligned DMA and explicit cache/ownership rules; MINIX IRQ subscriptions/acknowledgment; IPC with the native USB daemon/clients; SEF/RS lifecycle and least-required privileges in `etc/system.conf`. Do not replace MINIX IPC/ABI with NetBSD bus_space, bus_dma, autoconf, kernel locks or wscons. Build a small compatibility layer around the existing ring helper; unit-test ring generation/wrap, event acknowledgment, malformed or stale completion, timeouts, resets and disconnect before enabling the service. Put optional development activation behind an explicitly selected profile.

## M10c: native mass storage

First enumerate a disposable second USB block image while the installed guest boots from its already verified SATA disk. Exercise the USB client through actual guest blockdriver I/O (BOT/SCSI capacity, transfer bounds, read/write/compare/flush), inject transfer faults and unplug/replug with no writes to the SATA root image. Then arrange a native USB root profile: start the adapted HCD, hub and storage services in the early boot environment before mounting any root disk; make root identity and fstab agree with the new transport, and fail closed if the selected device is unavailable instead of booting another device. Add the necessary binaries/privileges to ramdisk build only after their dependencies and footprint are checked. Enable the manual M10a acceptance test first; consider promotion into regular CI only after actual guest success.

## M10d: USB HID, not PS/2 emulation

The shared USB2 boot-keyboard core now tracks continuity per device.
Initialize/reset the tracker before use, on disconnect, missed transfer,
or protocol change. A rollover/status report or malformed frame invalidates
its baseline without publishing a transition. The next valid report
returns a normalized full snapshot marked `baseline_only`; subsequent
complete reports return descriptive differences. The future input-service
adapter must explicitly resynchronize on a new baseline, not treat it as
an ordinary transition or synthesize missing input. The CPU-only fixtures
exercise held/reordered/released keys, modifier changes, rollover and
truncated/reserved frames, reset and independent tracker instances. No
input-service event injection, native enumeration or physical HID support
is enabled by this core.


After native enumeration and the MINIX HID-to-input-service adapter work, test a distinct guest with only emulated USB keyboard and mouse on xHCI, with no alternate input path. Require a QEMU machine/version that supports disabling i8042: check `qemu-system-x86_64 -machine pc,help` and launch with `-machine pc,accel=tcg,i8042=off`; explicitly disable vmport/alternate pointing hardware and verify the QMP device tree contains the intended USB HID devices and no PS/2 controller. Existing Ubuntu 22.04 QEMU 6.2 source [creates i8042 unconditionally](https://github.com/qemu/qemu/blob/v6.2.0/hw/i386/pc.c); newer [QEMU 8.2 PC source](https://github.com/qemu/qemu/blob/v8.2.0/hw/i386/pc.c) has the i8042 property. Use a runner with a verified suitable version, not an assumed option. A missing property is a blocker, not a pass. Confirm pckbd is not handling input and require guest-observed USB HID report delivery (press/release, modifier, pointer motion) to the MINIX input service; inject a nonce using QMP only after actual guest initialization and assert it appears through the input path, not through the serial-command harness. USB unplug/replug should not leave stale key states. A QMP keystroke on a machine that still has PS/2 input does not establish USB HID support. Physical hardware and HIL remain separate acceptance stages.
