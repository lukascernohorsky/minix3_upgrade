# Portable driver architecture

**English** | [Čeština](DRIVER-ARCHITECTURE.cs.md)

[README](../../README.md) · [Build](BUILD.md) · [Testing](TESTING.md)

## Design goal

Develop a device's common logic once for i386 and amd64, and isolate differences
in its attachment rather than maintaining two independent drivers. Preserve the
MINIX microkernel, message-based IPC, service isolation and restart model. This
is the development convention for future ports, not a claim that every existing
driver follows it or that a native amd64 release is ready.

The design takes inspiration from NetBSD's separation of machine-independent
(MI) controller logic, bus attachments and machine-dependent (MD) code. NetBSD's
kernel attachment model is a reference, not a replacement for MINIX services.

## Responsibility boundaries

| Part | Responsibility |
| --- | --- |
| Common core (MI) | C protocol logic, device state, feature negotiation, wire-format and descriptor metadata, ordinary CPU-only bookkeeping. No assumption about pointer width or bus address width. |
| Device model tables | Explicit supported device IDs, versions, features and documented model quirks. Keep these separate from architecture selection; an identified device is not automatically qualified. |
| Bus frontend | Discover and reserve a device through the appropriate MINIX interface; translate its resources and bus operations to the driver's narrow interface. PCI, USB and other frontends can differ while sharing protocol logic. |
| Architecture glue (MD) | Only differences that cannot be represented portably, such as platform address mapping and architectural ordering requirements. Common protocol code must not duplicate itself behind i386/amd64 conditionals. |
| MINIX service | The service owns instance state and integrates with the appropriate existing device-driver/IPC interfaces, SEF and RS. Startup, normal operation, stop and recovery have explicit states and are separately qualified. |

Use fixed-width integer types for wire formats and actual MINIX address/size
types at OS interfaces. Do not equate pointers with physical or device
addresses, or use native structure layout as a device protocol. Match device
byte order and alignment requirements explicitly. Keep the hardware adapter
and common data model testable independently. Introduce a new shared
abstraction only when multiple real attachments justify it; do not create a
general-purpose compatibility runtime in advance.

## MINIX service integration

Use existing MINIX PCI/resource interfaces and driver libraries rather than
transplanting NetBSD's autoconfiguration, kernel locks, bus-space/DMA or
wscons frameworks. Attach an experimental service only through its explicit
opt-in profile. Keep the appropriate service permissions and verified resource
ownership separate from the common code. Complete and test startup, shutdown,
resource cleanup and RS/SEF restart before claiming the service is recoverable.
A software state transition is not evidence that a device has stopped;
hardware ownership and completion require independent evidence. Do not enable
unqualified transport or add default boot activation simply because a CPU-only
core passes its tests.

## Examples already in the tree

Examples are from snapshot `ef00fc47dbb45ac85d0a196c139ded0420b527b1`;
the descriptions below do not qualify their physical operation.

- USB2: [device descriptor](../../minix/drivers/usb/usb2hcd/device_descriptor.c)
  and [hub metadata](../../minix/drivers/usb/usb2hcd/hub_metadata.c) separate
  data interpretation from controller access. The
  [USB2 service](../../minix/drivers/usb/usb2hcd/README.md) has staged control
  and metadata support; it is not proof of native runtime USB storage or HID.
- VirtIO: [libvirtio build](../../minix/lib/libvirtio/Makefile) shares the
  transport code and separate device-family cores, for example
  [entropy staging](../../minix/lib/libvirtio/virtio_rng_core.c).
  A prepared core does not establish a working guest device; see
  [VirtIO qualification](VIRTIO.md).
- ALE: [queue bookkeeping](../../minix/drivers/net/ale_probe/ale_queue.c)
  is separated from the [experimental control-plane service](../../minix/drivers/net/ale_probe/ale_probe.c).
  The [ALE documentation](../../minix/drivers/net/ale_probe/README.md) explains
  the diagnostic limits. It is not a qualified Ethernet interface on an
  Eee PC 1000H.

## Build and qualification

Maintain the shell `build.sh` and bmake toolchain. Select the target when
invoking the build, not in the protocol core: i386 uses machine/architecture
`i386/i386`; the isolated amd64 port uses `amd64/x86_64`. Keep tool, object,
destination and release outputs separate. The [i386 build guide](BUILD.md)
documents the tested build workflow. The amd64 target selection is part of
port development; do not interpret it as a working native 64-bit release.
Python may remain in existing test harnesses, but must not become the build
or architecture-selection system.

For each driver PR:

1. Record source revision, intended device model, affected interfaces,
   readiness state and any architecture-specific dependencies.
2. Run the common C fixtures with strict compiler warnings and, where
   applicable, UBSan and static analysis. Compile the actual target-header
   objects for ELF32 and ELF64 independently as the port allows, with UP/SMP
   configurations when relevant. Compare public ABI and wire-format layouts.
3. Prove service linking, startup and normal operation through guest-visible
   results in a separate qualified runtime test. Check normal stop and RS
   recovery, not only initialization messages. QEMU is the primary
   virtual target; qualify bhyve/Xen and physical hardware separately.
4. Keep unqualified functionality disabled. Mark each result as host fixture,
   target object/link, VM runtime, or physical runtime; do not infer one from
   another. Preserve stable master until the required full CI passes for
   the exact integrated commit.

Existing local entry points include
`sh releasetools/test_usb2hcd.sh`,
`sh releasetools/test_virtio_rng_core.sh`, and
`sh releasetools/test_ale_probe.sh`. They test bounded stages, not complete
device support.

## NetBSD reference and licensing

Use the immutable [NetBSD 11 reference tree](https://github.com/NetBSD/src/tree/654655e59c0a07a220db08a3e12954e2dd33b064).
For each port, record the upstream repository, exact commit and file/revision,
what was adapted, and what was independently implemented from a public
specification. Retain the applicable per-file copyright, license and
disclaimers; preserve binary-distribution notices where required. Do not
assume that every file has the same license. Record local changes separately
so future upstream comparisons remain reproducible.

Conceptual references: [NetBSD bus space tutorial](https://wiki.netbsd.org/tutorials/bus_space_tutorial/)
and [driver(9)](https://man.netbsd.org/driver.9). They describe NetBSD's own
kernel driver model; adapt only the separation of responsibilities to MINIX.

### Shared PCI and x86 interrupt headers for AMD64 storage

The original MINIX PCI register definitions now have one public,
architecture-independent source in `minix/pci_regs.h`. The two
`machine/pci.h` headers are aliases. The shared x86 interrupt header
keeps the existing i386 PIC/APIC values and legacy vectors, while the
AMD64 public header declares the currently implemented sixteen hardware
IRQs without importing the i386 software-interrupt gates. Installed
header and release-set manifests contain the new paths exactly once.

The real AHCI production Makefile now compiles its normal `ahci.o`
with strict format diagnostics against installed ELF32 and ELF64
headers, including both native AMD64 IPC profiles and UP/SMP settings.
Its diagnostic format arguments use exact integer widths. The existing
32-bit PCI BAR safety check is retained before a width-correct pointer
conversion. The PCI/VM/IRQ imports remain real service dependencies.
This is compiler qualification, not an activated device or DMA test.
The AMD64 storage build/boot graph remains unchanged until actual PCI
service, interrupt and mapping providers and ordinary storage I/O are
qualified; no installation or reboot is claimed.

### VirtIO RNG attachment

The optional [RNG service](VIRTIO.md#virtio-rng-service-opt-in-guest-qualification-pending)
owns PCI/DMA/IRQ state; the random service retains ownership of its
entropy pool. The shared staging core does not assert transport
quiescence. An authenticated, length-bounded grant transfers completed
bytes without extending the IPC envelope or crediting device-supplied
entropy. Target object and guest evidence remain separate.

### VirtIO console attachment

The optional single-port service owns separate RX/TX queues and
exports grant-based raw character I/O. The optional PTY adapter
delegates line discipline to the existing PTY service rather than
reimplementing terminal behavior in the hardware driver. Boot console
redirection and guest qualification are not implied.

### VirtIO-SCSI attachment

SCSI protocol encoding and command execution use the common PCI
transport and an isolated DMA bounce area. The existing blockdriver
and partition helper handle MINIX disk requests; only validated
completion data is copied back to grants. One fixed target/LUN per
controller is the first opt-in profile, not a fully qualified guest
or physical disk service.

### VirtIO 9P attachment

The opt-in read-only filesystem service owns the 9P session, PCI
transport, DMA buffers and fids; existing fsdriver handles VFS
dispatch and data grants. Wire identity is checked before publishing
native inode information, and host permissions are not imported.
The fixed isolated export profile deliberately excludes mutations,
links, nested mount points and root mounts. Host wire-peer evidence
does not establish real guest filesystem operation.

### VirtIO-FS attachment

The optional modern-only FUSE client uses the common PCI split queues
with separate request and high-priority lifetime operations. The
read-only VFS adapter bounds node and handle state and separates host
lookup counts from native references. It accepts neither host
credentials nor mutation operations and does not implement DAX.
Guest and external daemon interoperability are unqualified.

### VirtIO input attachment

The optional driver owns modern VirtIO event/status queues and DMA
slots, maps host codes to the existing USB HID inputdriver interface,
and delegates device ownership and TTY routing to the input server.
Capability checks, bounded interrupt processing and release of held
keys/buttons on lost events or reset keep device state separate from
the input server. Host fixture evidence is not guest qualification.

### VirtIO GPU attachment

The optional 2D framebuffer uses the common modern PCI control queue
and private resource backing. Existing framebuffer ioctls and grants
are independent of the wire resource lifetime. Fenced transfers,
scanout switches, detach and unref guard DMA ownership; device reset
precedes release on a protocol fault. No physical DMA addresses are
exported to clients. Host tests and guest probe compilation do not
establish actual display operation.

### VirtIO sound attachment

The optional PCM service implements the fixed MINIX audio character
ABI independently of the continuous hardware DMA assumptions of
libaudiodriver. The common modern PCI transport carries control,
event, TX and RX messages. The stream state machine verifies
completions and separates capture from playback; private bounce
buffers ensure user grants are not DMA targets. Low latency and real
guest backend behavior are not yet qualified.

### Synchronization with i386 CI 146 (2026-12-31)

The AMD64 candidate incorporates the qualified i386 master
`c69c67fec88030175d35212b39153e1acd0c0bc1`. The native VM inventory
now includes the common physical-page ownership object; the
libminc manifests include the shared explicit memory-clear provider.
The structured AMD64 startup still refuses configuration failures,
while successful service progress uses the non-error prefix understood by the
i386 BIOS verifier. Neither storage activation nor installed AMD64 SATA
boot is inferred from this source integration.
