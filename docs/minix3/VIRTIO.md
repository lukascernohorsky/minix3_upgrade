# VirtIO disk and network qualification

**English** | [Čeština](VIRTIO.cs.md)

[Build](BUILD.md) · [Testing](TESTING.md)

MINIX supports the legacy PCI transport and this change adds native VirtIO 1.x
PCI MMIO for non-transitional block (1af4:1042) and network (1af4:1041)
devices. Transitional devices continue using the legacy transport.
Both use split queues and INTx. The i386 implementation requires the MMIO
regions below 4 GiB. Packed queues, MSI-X, indirect IOMMU mappings, multiqueue
and network offloads are not qualified here.

## QEMU

Use a raw installed-system HDD image from the same build, and a matching
OVMF CODE/VARS pair. The example uses Ubuntu 24.04's 4 MiB firmware filenames; the i386 Ubuntu 24.04 full CI, including both legacy and modern VirtIO lanes, passed in [CI #109](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51661558606). On an older host, substitute both files from its matching firmware pair, never mix firmware sizes. The test harness uses a disposable disk snapshot
and a restricted virtual network; it checks the real boot, guest filesystem
writes, POSIX tests and connectivity to the QEMU user network gateway.

```sh
work=$(mktemp -d)
cp /usr/share/OVMF/OVMF_VARS_4M.fd "$work/legacy-vars.fd"
cp /usr/share/OVMF/OVMF_VARS_4M.fd "$work/modern-vars.fd"
python3 releasetools/test_minix_uefi.py --virtio --virtio-net \
  minix_x86_uefi.img /usr/share/OVMF/OVMF_CODE_4M.fd \
  "$work/legacy-vars.fd" "$work/legacy"
python3 releasetools/test_minix_uefi.py --virtio --virtio-net --virtio-modern \
  minix_x86_uefi.img /usr/share/OVMF/OVMF_CODE_4M.fd \
  "$work/modern-vars.fd" "$work/modern"
```

The modern lane disables legacy transport and asks OVMF to allocate PCI
MMIO below 4 GiB; the firmware must support this option. Both driver
initialization markers must appear in `uefi-serial.log`, and the status JSON
must report success. The full CI runs both lanes in parallel from one build;
a selected lane cannot be skipped without failing acceptance.

## FreeBSD bhyve

Use a FreeBSD host with VMM loaded and an appropriate UEFI firmware file.
The launcher copies the input image into a temporary directory, destroys
only its own VM and removes its temporary disk when it exits.

```sh
sh releasetools/boot_minix_bhyve.sh minix_x86_uefi.img /path/to/BHYVE_UEFI.fd 1 virtio-blk
# Optional: use an already configured, isolated host TAP interface.
MINIX_BHYVE_TAP=tap0 sh releasetools/boot_minix_bhyve.sh \
  minix_x86_uefi.img /path/to/BHYVE_UEFI.fd 1 virtio-blk
```

Configure addresses for the isolated link on host and guest. Check `id -u`,
`uname -a`, `mount`, `ifconfig` and ping the host address on that link.
The launcher does not create TAP devices, bridges or alter host networking.
The supplied bhyve version determines which transport its devices expose;
modern-only bhyve runtime compatibility has not been demonstrated.

## VirtIO RNG service (opt-in, guest qualification pending)

The i386 build installs `/service/virtio_rng`, a separate user-space
service using the existing legacy/modern PCI split queue and INTx
transport (device IDs 1af4:1005 and 1af4:1044). It submits one aligned
256-byte writable DMA buffer, validates completion ownership and byte
length, and passes only the completed bytes via a read-only grant to
the current `random` service endpoint. The receiver checks the sender
against the RS/DS label, validates the grant and length and mixes the
actual bytes into SHA-256 pool zero with **zero** entropy credit.
This deliberately cannot make an unseeded system readable on its own:
the existing seed threshold and kernel entropy sources are unchanged.
No changes to IPC payload layouts or default boot activation are needed.

The driver polls once per second as an interrupt fallback and limits
submissions to one per alarm. Empty completions add nothing; partial
ones add exactly the returned bytes. A stalled request, malformed
completion or shutdown resets the device before returning DMA memory.
As for existing VirtIO drivers, an unconfirmed reset is a transport
fault, not evidence that DMA memory may be reclaimed safely.

Host fixture (actual service, ingress, SHA-256 pool and staging with
deterministic queue/IPC doubles), UBSan, and actual target objects:

```sh
sh releasetools/test_virtio_rng_service.sh
VIRTIO_RNG_UBSAN=1 sh releasetools/test_virtio_rng_service.sh
sh releasetools/test_virtio_rng_core.sh
```

The service/receiver/random objects compile for i386 UP/SMP and both
native AMD64 IPC profiles (56/120). This is not a native service link
or proof of real device operation. The following **unrun** guest checks
require a newly built i386 HDD image, QEMU and matching OVMF firmware:

```sh
work=$(mktemp -d)
cp /usr/share/OVMF/OVMF_VARS_4M.fd "$work/legacy-vars.fd"
cp /usr/share/OVMF/OVMF_VARS_4M.fd "$work/modern-vars.fd"
python3 releasetools/test_minix_uefi.py --virtio-rng \
  minix_x86_uefi.img /usr/share/OVMF/OVMF_CODE_4M.fd \
  "$work/legacy-vars.fd" "$work/legacy"
python3 releasetools/test_minix_uefi.py --virtio-rng --virtio-modern \
  minix_x86_uefi.img /usr/share/OVMF/OVMF_CODE_4M.fd \
  "$work/modern-vars.fd" "$work/modern"
```

The guest probe starts/stops the service twice, reads 32 bytes from
`/dev/urandom` on each start and requires actual pool-delivery markers
in serial output for both instances. The RNG service is not activated
automatically; bhyve qualification is also pending.

## VirtIO console staging core (historical preparation)

A second CPU-only helper stages raw single-port console bytes in two
256-byte buffers. The receive path reserves at most the free capacity
before accepting an independently completed sequence for the matching
receive ticket. Short or empty completions release unused reservation
space; reads consume only accepted bytes, in order without conversion.
Previously buffered data can be read while one receive reservation is
pending. The receive and transmit ticket sequences are independent.
The transmit path reserves one logical prefix without consuming it,
assigning an increasing instance-local ticket; only its matching
completion removes the prefix, after independent transport completion.
An unrelated logical ticket stops staging rather than consuming the
wrong prefix. This is not a device ID or transport authorization.
Both paths report backpressure instead of silently discarding data.
No PCI access, queue activation, DMA, service, device node, host terminal
or system console integration occurs in this stage. Stopping the helper
does not establish that hardware is quiescent.

```sh
sh releasetools/test_virtio_console_core.sh
```

This checks independent ingress and egress, partial reads/writes,
reservation/consumption and stop behavior, plus the actual ELF32 core
object. The staging test alone is not device or guest qualification; the separate optional service is described below.

The separate console configuration helper interprets a CPU-owned coherent
modern/x86 snapshot: port-zero dimensions with the SIZE feature and the
reported maximum port count with MULTIPORT. An absent feature produces
no corresponding metadata; reported zero dimensions remain zero.
This does not negotiate features, create ports, execute control messages,
write emergency output, or attach a terminal. See
[VirtIO 1.3, section 5.3](https://docs.oasis-open.org/virtio/virtio/v1.3/virtio-v1.3.html).
The console fixture checks feature-dependent field validity and a normal
132-column, 43-row console.

The common console helper also describes the reported text grid of
port zero, preserving a present zero dimension separately from an
absent size. Nonzero rows and columns yield a nominal character
cell count, not a byte buffer size, device readiness, resize event
or allocation. No default dimensions are fabricated. Ordinary
fixtures cover 132×43, 80×25, partial and absent size reports.

## VirtIO 9P read-only metadata preparation (not enabled)

The CPU-only 9P2000.L wire helper prepares version negotiation
(4–64 KiB messages) and a fixed read-only metadata query for a fid
already authorized by the future caller. It preserves 64-bit sizes
and file identifiers even in the i386 build; unsupported metadata
is not exposed as valid. There is no session, attach, path traversal,
open/read/write operation, transport activation, mount or device
service. The eventual service must enforce read-only export policy and
fid/tag ownership independently. A completed CPU buffer, not a live
device, is the input to the decoder.

Wire definitions were checked against [QEMU v10.2.0 9P](https://github.com/qemu/qemu/blob/v10.2.0/hw/9pfs/9p.h),
its [version and getattr handlers](https://github.com/qemu/qemu/blob/v10.2.0/hw/9pfs/9p.c),
and [Linux v6.12 protocol formats](https://github.com/torvalds/linux/blob/v6.12/net/9p/protocol.c).
The helper is an independent implementation of these wire definitions.

```sh
sh releasetools/test_virtio_9p_core.sh
```

This checks standard version and metadata messages, an ordinary file
larger than 4 GiB, and the actual ELF32 core object. Runtime in QEMU or
bhyve and native filesystem integration remain future work.

The common metadata helper additionally summarizes an already
decoded 9P2000.L attribute record as a descriptive regular file,
directory, symlink, other or unknown kind and an optional reported
byte size. It uses the wire type-bit values rather than native mode
constants and distinguishes a missing size from a reported zero.
No permissions, object identities, link targets or paths are
interpreted, and no server, file or transport operation is performed.
Wire type reference:
[Linux v6.12 stat UAPI](https://github.com/torvalds/linux/blob/v6.12/include/uapi/linux/stat.h).

A separate optional timestamp decoder preserves the wire 64-bit
seconds and a checked nanosecond fraction for access, modification,
change and birth times present in an already supplied reply.
Absent time fields remain absent. It does not change the fixed
request mask, convert to native time, interpret host/guest clock
trust, or access a file, server or transport. Fixtures include
fractional times and reported seconds beyond 2038. Wire layout:
[Linux v6.12 9P structures](https://github.com/torvalds/linux/blob/v6.12/include/net/9p/9p.h).

## VirtIO-SCSI disk metadata preparation (not enabled)

The CPU-only helper decodes an independently copied modern little-endian
VirtIO-SCSI configuration and standard direct-access disk INQUIRY and
READ CAPACITY(10)/(16) metadata in SCSI big-endian order. It retains
64-bit last LBA, block count and byte capacity on i386, recognizes the
capacity-10 sentinel, rejects unrepresentable capacity, and retains
raw fixed-width vendor/product/revision bytes. No SCSI command is
constructed or issued. No allocation, queue activation, DMA, interrupt,
storage service, device node or mount occurs. Physical-sector properties,
protection information, supported logical block sizes and runtime
transport ownership remain separate qualifications.

Wire definitions were checked against existing MINIX USB storage and
AHCI SCSI/ATAPI metadata layouts, the pinned NetBSD 11
[scsipi disk definitions](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/scsipi/scsipi_disk.h),
[INQUIRY definitions](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/scsipi/scsipi_all.h)
and the [Linux v6.12 VirtIO-SCSI configuration](https://github.com/torvalds/linux/blob/v6.12/include/uapi/linux/virtio_scsi.h).
The helper independently implements only these wire definitions.

```sh
sh releasetools/test_virtio_scsi_core.sh
```

This checks standard metadata, including a one-block medium, a disk
larger than 4 GiB, and 64-bit LBA with 4096-byte logical blocks, plus
the actual ELF32 core object. It does not qualify QEMU or bhyve SCSI
device execution.

The common SCSI identity helper also derives separate human-readable
labels from already decoded fixed-width inquiry fields. It preserves
interior spaces, removes trailing padding, renders non-printable ASCII
bytes as question marks and terminates each display string. Original
wire metadata is unchanged. The labels are not a unique identifier,
a device path, an access decision or a storage operation. Ordinary
fixtures cover padded and full-width names and an unspecified revision.

The optional READ CAPACITY(16) geometry decoder interprets separately
the reported logical-block-per-physical-block exponent and lowest
aligned logical-block value, where the response version defines these
fields. It computes the corresponding numerical byte values using
the already decoded logical block length. This is reported geometry
only, not proof of actual physical alignment or an I/O requirement;
protection and provisioning fields are not interpreted. Layout reference:
[pinned NetBSD 11 SCSI disk header](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/scsipi/scsipi_disk.h).
The independent metadata fixture covers 4096-byte logical/physical
blocks and 512-byte logical blocks with reported 4096-byte physical units.

A separate comparison helper reports the ordering and exact unsigned
byte-count difference of two already decoded capacity descriptions,
along with equality of logical block size and block count. Equal byte
capacity need not imply equal logical block geometry. The fixture
compares independent 512-byte and 4096-byte descriptions of 5 GiB,
identical metadata, and a larger nominal capacity. This establishes
neither device identity nor an operation, replacement decision,
resize, I/O eligibility or alignment policy.

## VirtIO input capability preparation (not enabled)

The CPU-only helper decodes an independently obtained coherent modern
VirtIO input configuration snapshot: raw device name, little-endian
identity fields, bounded property/event capability bitmaps and signed
absolute-axis ranges. Empty bitmap responses represent unavailable
capabilities. No selection register is accessed; the surrounding
transport must establish coherency and ownership before decoding.
No keyboard/mouse event generation, event ingestion/publication, input
translation, queue activation, DMA, interrupt, device service or HID
binding occurs. Serial identity is outside this stage.

Wire definitions were checked against the
[Linux v6.12 VirtIO input configuration](https://github.com/torvalds/linux/blob/v6.12/include/uapi/linux/virtio_input.h)
and its [device configuration use](https://github.com/torvalds/linux/blob/v6.12/drivers/virtio/virtio_input.c).
This helper independently implements only metadata decoding.

```sh
sh releasetools/test_virtio_input_core.sh
```

The host test checks the ordinary keyboard and relative-motion bitmaps,
empty capabilities and tablet/joystick axes, including a signed minimum.
It also compiles the actual ELF32 core. No QEMU/bhyve device runtime is
claimed.

The common absolute-axis helper additionally projects hypothetical
numeric coordinates into a caller-supplied logical index interval.
Endpoints map exactly and intermediate fractional indices round down,
using a wide intermediate for signed-axis arithmetic. This is purely
a coordinate calculation from reported metadata, not calibration,
event delivery, pointer movement or a display association. Fixtures
use ordinary tablet and signed joystick coordinate intervals.

## VirtIO GPU display metadata preparation (not enabled)

The CPU-only helper decodes the modern little-endian configuration
snapshot and independently completed unfenced context-zero DISPLAY_INFO
response. It records pending display flags, supported scanout count
(up to 16), raw capability-set count and the enabled display rectangles.
Disabled scanouts are not display modes. It checks logical rectangle
bounds without using dimensions to allocate resources. No event
acknowledgement, command construction or execution, rendering, resource
allocation, framebuffer mapping, queue activation, DMA, interrupt,
driver service or connection to the existing MINIX framebuffer occurs.
The future transport must independently prove ownership and completion;
mode/format/stride validation remains a separate qualification.

Wire definitions were checked against the
[Linux v6.12 VirtIO GPU UAPI](https://github.com/torvalds/linux/blob/v6.12/include/uapi/linux/virtio_gpu.h).
This is an independent metadata-only implementation.

```sh
sh releasetools/test_virtio_gpu_core.sh
```

The test checks ordinary dual-display geometry, a disabled scanout,
headless metadata and single-display reconfiguration. It also compiles
the actual ELF32 core; no QEMU or bhyve rendering/device test is claimed.

The common display core also calculates the bounding rectangle of
enabled scanout metadata. It describes the reported topology, including
nonzero origins and overlapping outputs. It reports no rectangle for
a headless guest and does not allocate or describe a framebuffer.
The fixture covers adjacent, overlapping and headless layouts.

The geometry helper also resolves a local desktop coordinate to an
enabled scanout and a coordinate within its rectangle. Overlap uses
the lowest scanout index. Uncovered points, including holes in a
bounding rectangle and headless mode, have no location. This is purely
a coordinate calculation; it neither changes the selected output nor
generates input or rendering events.

An enabled scanout can also be described by its exact reduced logical
width:height ratio, for example 16:9 or 9:16. A disabled output has no
ratio. This is a geometric observation only, not physical pixel shape,
framebuffer sizing, mode selection or rendering. Fixtures cover landscape,
portrait, square and compact desktop layouts.

## VirtIO balloon reporting metadata preparation (not enabled)

The CPU-only helper decodes the base modern little-endian configuration
fields (requested and reported page counts) and an already available
CPU-owned sequence of basic statistics records. It uses the protocol's
fixed 4-KiB wire page unit, including values above 4 GiB on i386, and
reports the signed byte difference as status only. Reverse conversions
require a representable exact count. Statistics retain original units
and an explicit presence bitmap; absent or unsupported values are not
presented as valid. No memory allocation, release, ownership change,
guest memory examination, optional config field handling, stats
publication, device write, queue activation, DMA, interrupt, VM or RS
integration occurs. The difference is not a request to release memory.

Wire definitions were checked against the
[Linux v6.12 VirtIO balloon UAPI](https://github.com/torvalds/linux/blob/v6.12/include/uapi/linux/virtio_balloon.h).
The helper independently implements only CPU-side metadata.

```sh
sh releasetools/test_virtio_balloon_core.sh
```

The test checks ordinary status values and statistics, 4-KiB units
through the representable range and the actual ELF32 core. No QEMU or
bhyve balloon runtime is claimed.

The common statistics helper can also compare two supplied counter
snapshots when their source and counter lifetime are independently
established. It reports numerical swap-byte and fault-count differences
only for present, nondecreasing counters. Unavailable or decreasing
counters have no delta; memory-size gauges are not treated as counters.
No rate, memory-pressure assessment or allocation/reclaim operation
is implied. See
[VirtIO 1.3, section 5.5.6.4](https://docs.oasis-open.org/virtio/virtio/v1.3/virtio-v1.3.html).

A display-oriented memory summary separates the four reported byte
gauges (total, free, available and caches) from event counters. It
preserves the presence markers and includes a numerical total-minus-free
complement only when both quantities are supplied and comparable.
It deliberately does not infer a missing available gauge or treat the
complement as a memory-usage, pressure or reclaim decision. Ordinary
fixtures cover a large complete pair and a partial available/cache report.

## VirtIO-fs initialization metadata preparation (not enabled)

The CPU-only helper decodes the modern little-endian configuration
(tag bytes and raw request-queue count) and a completed full-length
FUSE 7.23–7.41 INIT response on x86, preserving a 64-bit request ID
and raw limits/flags, including extended flags where present. The tag
remains a bounded byte field, not a pathname. Metadata alone does not
select features, authorize access or provide resource allocation limits.
No request construction, session, path traversal, file access, mount,
service, queue activation, DMA, interrupt, DAX or mapping occurs.
The eventual transport must independently establish ownership and
response identity, and a filesystem service must enforce access policy.
No older compatibility INIT variant is claimed here.

Wire definitions were checked against Linux v6.12
[VirtIO-fs configuration](https://github.com/torvalds/linux/blob/v6.12/include/uapi/linux/virtio_fs.h)
and [FUSE UAPI](https://github.com/torvalds/linux/blob/v6.12/include/uapi/linux/fuse.h).
The helper independently implements only CPU-side metadata decoding.

```sh
sh releasetools/test_virtio_fs_core.sh
```

The test checks ordinary short and full-width tags, base and extended
INIT metadata, a request ID above 32 bits and the actual ELF32 core.
No QEMU or bhyve device runtime is claimed.

## VirtIO sound capability preparation (not enabled)

The CPU-only helper decodes the base modern little-endian configuration
counts and one independently completed PCM, jack or channel-map info
record. It preserves 64-bit format/rate bitmaps, direction, channel
range, raw HDA metadata, connection state and up to 18 channel positions.
These records describe advertised capabilities only: they do not
select an audio format, qualify sample buffering or permit capture or
playback. No control request construction, sample/event processing,
queue activation, DMA, interrupt, service, mixer or existing MINIX sound
driver binding occurs. Optional controls and transport ownership and
completion remain separately qualified.

Wire definitions were checked against the
[Linux v6.12 VirtIO sound UAPI](https://github.com/torvalds/linux/blob/v6.12/include/uapi/linux/virtio_snd.h).
This is an independent metadata-only implementation.

```sh
sh releasetools/test_virtio_snd_core.sh
```

The test checks ordinary PCM capability flags, direction descriptors,
jack connection metadata and a stereo map, plus the actual ELF32 core.
No sound playback, capture or QEMU/bhyve runtime is claimed.

The common sound core additionally derives arithmetic geometry for
advertised linear integer PCM combinations: channel count, valid
sample width, physical sample width, frame size, frame rate and numeric
byte rate. Packed 24-bit samples and 24-bit values stored in 32-bit
containers remain distinct. The helper does not choose device parameters,
set buffer limits, process samples, start playback or capture. The
ordinary stereo/mono tests use CD and 48 kHz rates. See
[VirtIO 1.3, section 5.14.6.6.2](https://docs.oasis-open.org/virtio/virtio/v1.3/virtio-v1.3.html).

Frame-duration arithmetic converts a numerical frame count and nonzero
rate into separate whole seconds and fractional nanoseconds (rounded
down). Keeping the fields separate avoids assuming that an entire
duration fits in a single nanosecond counter. It does not measure a
device clock, calculate a scheduling deadline or operate a sound stream.
The fixture covers ordinary 44.1/48 kHz duration, a fractional second,
an empty count and a long counter above 32 bits.

A further common-core helper intersects the advertised linear integer
PCM format/rate masks and channel ranges of two stream metadata records.
Only identifiers with supported numerical geometry are returned. This
describes common media representation, not a selected format, media
route, authorization, negotiation or audio operation. Ordinary tests
compare overlapping stereo capabilities and disjoint mono/stereo ranges.

The common PCM helper also decomposes a numerical byte count into
whole frames and remaining bytes using a nonzero reported frame size.
It preserves the exact remainder without rounding up, accessing a
buffer, choosing a transfer length or operating a stream. The ordinary
fixture covers 16-bit stereo, packed 24-bit stereo, empty quantity
and a count above 32 bits.

## VirtIO memory configuration metadata preparation (not enabled)

The CPU-only helper decodes the modern little-endian configuration
snapshot: 64-bit block size, region address/size, usable, plugged and
requested quantities and their exact block counts. A NUMA node ID is
published only when the caller independently knows the ACPI PXM
feature is present. It checks representable region arithmetic and
block-aligned counts. Metadata at or above 4 GiB remains 64-bit on i386;
an address is a number, not a dereferenceable process pointer. A
requested/plugged difference is not a memory plug/unplug operation.
No request construction, device action, VM/RS integration, mapping,
allocation, release, ownership change, memory inspection, queue
activation, DMA or interrupt occurs.

Wire definitions were checked against the
[Linux v6.12 VirtIO memory UAPI](https://github.com/torvalds/linux/blob/v6.12/include/uapi/linux/virtio_mem.h).
This is an independent metadata-only implementation.

```sh
sh releasetools/test_virtio_mem_core.sh
```

The test checks ordinary coherent snapshots of a large region,
requested-size changes and optional node identity, including an
empty usable region and the actual ELF32 core. No QEMU/bhyve runtime
or memory hotplug operation is claimed.

## VirtIO persistent-memory metadata preparation (not enabled)

The CPU-only PMEM decoder interprets a coherent modern little-endian
configuration containing a numerical start and size and calculates the
exclusive end without narrowing to i386 pointers. Empty regions and
ranges whose exclusive end is not representable are not published.
The separate shared-memory-region feature is not decoded here. No
mapping, device access, allocation, flush, storage use or persistence
guarantee is implied. See
[VirtIO 1.3, section 5.19](https://docs.oasis-open.org/virtio/virtio/v1.3/virtio-v1.3.html).

```sh
sh releasetools/test_virtio_pmem_core.sh
```

The test checks ordinary region metadata above 4 GiB, the unsupported
shared-region mode, and actual MINIX i386 ELF32 compilation.

### Local staging status

The CPU-only RNG and console helpers provide read-only snapshots for
future single-threaded service scheduling. RNG reports its phase,
requested and buffered byte counts; console reports readable and
reserved bytes, free unreserved capacity and staged TX including its
reserved prefix. Stopped instances have no staged bytes or capacity.
These internal C snapshots do not expose payloads or ticket values, are
not a wire/IPC format, and do not indicate device readiness or completion.
The existing RNG and console tests cover their normal lifecycle.

## Common core data-model build check

```sh
sh releasetools/test_virtio_core_models.sh
```

The same device-family C sources are compiled as real MINIX i386 ELF32
objects and host x86-64 ELF64 objects. This verifies that source-level
CPU-only code does not require separate 32-bit and 64-bit implementation.
The x86-64 result uses host standard headers, not native MINIX amd64
headers (those are maintained in the separate port). Native amd64 linking,
service recovery and guest runtime remain separate qualification stages.
The per-family host UBSan fixtures are still required. All eleven standalone
checks and the common data-model check use the same ELF verifier: the
inspector must exit successfully and report the expected class, machine
and relocatable object type. Test its failure propagation with actual
standalone fixtures (no device access):

```sh
sh releasetools/test_virtio_core_elf_status.sh
```

For an additional actual MINIX amd64 target-header object check, use a
locally fetched immutable port revision, for example:

```sh
git fetch --depth=1 origin 1c4deea5ddf71207c9ae8224b2c928bc2f810e3b
MINIX_AMD64_HEADER_REF=1c4deea5ddf71207c9ae8224b2c928bc2f810e3b \
  sh releasetools/test_virtio_core_models.sh
```

The optional mode extracts only headers from that exact local revision
and builds the same common sources with no host libc header fallback.
It never switches branches, changes the port or links a MINIX amd64
service. Without the option, the separate host LP64 check is unchanged.

## Performance and limits

Compare identical guest images, CPU counts, RAM and host storage using
ordinary temporary-file reads/writes and a controlled network peer. Do not
benchmark writes to a raw physical disk. Record throughput, latency, CPU
usage and correctness. Host-side register and queue fixtures do not establish
guest performance; QEMU and bhyve runtime measurements remain necessary.

The optional display pair inventory classifies unordered enabled
rectangles as exactly coincident, overlapping with nonzero area, or
disjoint (including touching edges). Coincident geometry is not evidence
of actual mirroring. Disabled outputs do not participate. It is descriptive
metadata only, not a rendering policy or hardware command.

The inverse absolute-axis metadata helper returns the inclusive range of
integer source coordinates that map to a supplied logical index. Sparse
logical indices can have no matching coordinate; that is reported
separately. This describes arithmetic buckets only, not calibration,
a pointer movement or an input event.

### i386 VirtIO block open qualification

Opening an absent or empty partition now returns `ENXIO` after the ordinary
first-open partition scan, without adding an open reference or expanding the
worker pool. Valid whole-disk, primary and subpartition opens retain the same
path; read-only write refusal is unchanged. The production-function fixture
checks first and repeated opens, changed partition tables, invalid minors and
worker/reference bookkeeping with inert geometry, separately from actual
ELF32 driver builds and memory-disk transfer checks. Physical hardware and
persistent-device operation are not established by this host fixture.

### Final-close durability status

When the device negotiated FLUSH support, VirtIO Block now propagates a
failed final-close flush through the block-driver close reply. A failed
flush does not retain an open reference, prevent worker-pool contraction,
or prevent a pending driver shutdown. Devices without FLUSH retain normal
close behavior; an explicit flush still returns `EOPNOTSUPP`.
The actual driver in-memory regression covers ordinary nonfinal and final
close, successful flush, legal I/O error, queue submission error, unsupported
flush, repeated close, and pending shutdown; strict ELF32 UP/SMP objects
and fixture links are checked independently. This is not a physical disk
persistence or live QEMU device qualification.

### Physical span accounting for reads and writes

The existing `sys_vumap` interface can split one virtual vector into
multiple physical spans and return a prefix if the descriptor array fills.
VirtIO Block now validates the exact requested byte total across the
returned spans before submission, and preserves alignment, descriptor
capacity and the original read/write mapping access. A partial mapping
returns an error without queuing a transfer or reporting untransferred
bytes as complete. The memory-disk fixture exercises split read/write,
data and descriptor direction, and a capacity-limited prefix alongside
the ordinary contiguous, EOF and flush cases. The actual ELF32 UP/SMP
objects and fixture links are qualified separately from guest execution;
no persistent-device or physical SSD result is implied.

### Optional single-port console service and PTY adapter

The experimental i386 `virtio_console` service (PCI IDs 1af4:1003 and
1af4:1043) uses independent legacy/modern RX and TX queues. Each has
one aligned descriptor and bounded staging. The character-device
interface uses grants, blocking/nonblocking I/O, cancellation and select
notifications. A stopped service rejects further I/O; a TX timeout or
invalid completion stops/resets it before DMA buffers are released.
An idle RX request is legitimate and is not timed out. An empty RX
completion from an IRQ is deferred until the next periodic poll, even
if a user reads or TX completes meanwhile. Stop/restart clears this
deferral; the first RX submission of the new instance is not delayed.
No multiport,
size or emergency-write feature is negotiated. It does not replace the
boot console.

The optional `vconsole-tty` adapter opens a real PTY slave in the
existing MINIX PTY service and relays the raw console bidirectionally.
The PTY provides canonical input, echo and termios; the adapter never
starts a shell, login, or other application. It prints the slave path
and must be stopped before the raw service is taken down. No automatic
node creation or startup is enabled.

```sh
sh releasetools/test_virtio_console_service.sh
VIRTIO_CONSOLE_UBSAN=1 sh releasetools/test_virtio_console_service.sh
```

The host tests use actual service callbacks with queue/grant doubles
and the actual PTY adapter with a real host PTY. Actual target objects
compile for i386 UP/SMP and AMD64 56/120; the native link and MINIX
guest PTY/device operation remain unqualified.

For manual QEMU qualification, append the following to the normal
standalone installed-image boot command (use a private socket path):

```sh
-chardev socket,id=vc,path=/tmp/minix-vconsole.sock,server=on,wait=off \
-device virtio-serial-pci,id=vserial,disable-modern=on \
-device virtconsole,bus=vserial.0,chardev=vc
```

For modern-only use `disable-legacy=on,disable-modern=off` instead;
retain the existing below-4GiB MMIO firmware option for i386.
Inside the guest, as administrator, on a disposable image:

```sh
mknod /dev/vconsole c 135 0
chmod 600 /dev/vconsole
minix-service up /service/virtio_console -dev /dev/vconsole
vconsole-tty /dev/vconsole >/tmp/vconsole-pty &
bridge=$!
# Once the adapter has printed a slave path:
tty=$(cat /tmp/vconsole-pty)
IFS= read -r line < "$tty"
test "$line" = 'virtio-console-input' && printf '%s\n' virtio-console-output > "$tty"
kill "$bridge"
minix-service down virtio_console
rm /dev/vconsole /tmp/vconsole-pty
```

From the QEMU host connect to the private socket using `nc -U`,
send the exact input line and require the output line (not the input
echo). Repeat service start/stop and test with modern-only as well
as legacy. This procedure has **not** been run in a MINIX guest or bhyve.

### Optional VirtIO-SCSI direct-access disk service

The experimental i386 `/service/virtio_scsi` service (PCI IDs
1af4:1004 and 1af4:1048) attaches one selected target, LUN 0, on
one controller instance. It uses the common split PCI queues (control,
event and request 0/1/2), but does not negotiate hotplug or task
management. Only the request queue is used in this profile. It probes
a non-removable direct-access disk with INQUIRY, TEST UNIT READY and
READ CAPACITY(10), falling back to READ CAPACITY(16) on the sentinel.
The byte count and logical block size are checked before I/O.

Read/write use actual READ(16)/WRITE(16) commands with a bounded 32 KiB
contiguous bounce area, further limited by device max_sectors. Grant
copy permissions, descriptor direction, completion length, residual,
SCSI status, and response are checked. Forced writes set FUA; explicit
DIOCFLUSH and final dirty close issue SYNCHRONIZE CACHE(10). No failed
write is silently retried. A 5000-poll timeout (1 ms delays) or invalid
transport completion resets before releasing DMA buffers. The current
single-threaded service uses polling; INTx is acknowledged/re-enabled.
This is not a multiqueue storage or physical SCSI qualification.

Whole-disk major 136/minor 0 is opt-in. The existing partition helper
handles 512-byte logical blocks; 4Kn disks expose only the whole disk,
not automatically interpreted partitions. No boot path or default
service activation is added.

```sh
sh releasetools/test_virtio_scsi_service.sh
VIRTIO_SCSI_UBSAN=1 sh releasetools/test_virtio_scsi_service.sh
```

Actual CDB construction, memory-disk read/write, partition offsets,
FUA, capacity and flush errors, grant refusal, short result and
timeout/reset are exercised using host transport doubles. Real
i386 UP/SMP and AMD64 56/120 objects compile. A native service link
and real QEMU/bhyve operation are pending.

For guest qualification, create a **disposable** raw scratch disk
and append the following to the installed-image QEMU launcher:

```sh
qemu-img create -f raw scsi-scratch.img 32M
# QEMU extra options:
-drive file=scsi-scratch.img,format=raw,if=none,id=sd0 \
-device virtio-scsi-pci,id=scsibus,disable-modern=on \
-device scsi-hd,bus=scsibus.0,drive=sd0,scsi-id=0,lun=0
```

For modern-only use `disable-legacy=on,disable-modern=off` and the
existing below-4GiB MMIO firmware setting for i386. In the guest:

```sh
mknod /dev/vscsi0 b 136 0
chmod 600 /dev/vscsi0
minix-service up /service/virtio_scsi -dev /dev/vscsi0
# Write and read on the scratch device only; never use the boot disk.
printf '%s\n' 'virtio-scsi-qualification' >/tmp/scsi-marker
dd if=/tmp/scsi-marker of=/tmp/scsi-sector bs=512 count=1 conv=sync
dd if=/tmp/scsi-sector of=/dev/vscsi0 bs=512 count=1
dd if=/dev/vscsi0 of=/tmp/scsi-read bs=512 count=1
cmp /tmp/scsi-sector /tmp/scsi-read
minix-service down virtio_scsi
```

Check the capacity marker against 32 MiB/512-byte sectors and verify
the sector in the host scratch image after QEMU stops (no snapshot
overlay for this scratch disk). Repeat legacy and modern-only, and
verify an independent explicit DIOCFLUSH and a failed-target case.
The procedure is specified but **not run** on MINIX.

### VirtIO 9P read-only filesystem service (guest qualification pending)

The optional `virtio_9p` user service attaches one VirtIO PCI 9P device
through the existing split-queue transport. It negotiates 9P2000.L and
uses actual request/response DMA for attach, walk, getattr, lopen,
read, readdir and clunk. The MINIX fsdriver callbacks implement
read-only mounting, lookup, metadata, file data and directory cookies.
The service accepts only the fixed mount tag `minix-ro`, rejects a
writable or root mount, and never issues a mutation RPC. Device data
cannot confer local privileges: directories are root-owned 0500,
files 0400, symlinks/special files cannot be opened, and dot-dot is
resolved inside the locally tracked export tree. No host paths,
extended attributes, timestamps, writable mounts or nested mount
points are provided. One bounded session, 256 tracked nodes, separate
walking/open fids and bounded RPC polling are used; malformed
responses or timeouts cause reset before DMA storage is released.

The host must independently export **only an isolated read-only test
directory**, with no sensitive files or links, e.g.:

```sh
# Extra QEMU options for legacy transport, after creating the test directory:
-fsdev local,id=ro,path=/private/test,security_model=none,readonly=on \
-device virtio-9p-pci,fsdev=ro,mount_tag=minix-ro,disable-modern=on
# For modern-only: disable-legacy=on,disable-modern=off.
```

With a built MINIX guest, mount the filesystem as root, using the
MINIX mount frontend for filesystem service `virtio_9p`:
```sh
mkdir -p /mnt/p9
mount -r -t virtio_9p none /mnt/p9
ls -l /mnt/p9
cat /mnt/p9/test-file
# Verify writing fails; unmount and independently repeat:
umount /mnt/p9
```

Guest qualification requires the real host directory listing, exact bytes,
offset reads, failures for missing/special files and mutations, reset,
and both PCI transport modes. The commands have **not** been executed
in a MINIX guest; service linking and guest VFS lifecycle are pending.

```sh
sh releasetools/test_virtio_9p_core.sh
sh releasetools/test_virtio_9p_service.sh
VIRTIO_9P_UBSAN=1 sh releasetools/test_virtio_9p_service.sh
```

The service fixture exercises the actual source with a strict wire
peer (including full-width QIDs, fid lifetime, directory cookies,
offset reads, read-only rejection, remount, malformed replies, timeout
and reset-before-free). It compiles the service source against actual
MINIX headers for i386 UP/SMP and AMD64 56/120; it does not prove a
guest, a native service link, actual DMA or kernel grant operation.

### VirtIO-FS read-only filesystem service (guest qualification pending)

The optional `virtio_fs` service implements the native FUSE protocol
over modern VirtIO PCI (device 26). It uses the existing split-queue
transport, one request queue and one high-priority queue. A fixed
`minix-ro` tag and exactly one request queue are required. The driver
negotiates FUSE 7.23–7.31 without optional feature flags. It performs
INIT, GETATTR, LOOKUP, OPEN/OPENDIR, READ/READDIR, RELEASE/RELEASEDIR,
FORGET and DESTROY. The high-priority no-reply FORGET chain is reclaimed
before reuse. Node IDs, generations, native inode identities, lookup
counts, directory offsets and completion IDs are validated. A bounded
256-node cache ties local VFS references to server lookup counts;
release precedes forget, and root/dot-dot remain local. Root-owned 0500
directories and 0400 regular files are exposed; symlinks, special
devices, mutations, writable/root mounts, xattrs, timestamps, DAX,
writeback and nested mountpoints are excluded. The common reset path
quiesces the device before freeing DMA; RPC timeouts and malformed
completions fail closed.

The host daemon must independently expose an isolated **read-only**
directory without sensitive data or links. Launch a compatible
virtiofsd using its version-specific read-only export option and
Unix socket. QEMU must use shared guest RAM, and can attach that socket
with these extra options (adapt the existing launcher and memory size):

```sh
-chardev socket,id=fs0,path=/private/test/virtiofs.sock \
-device vhost-user-fs-pci,chardev=fs0,tag=minix-ro,num-request-queues=1
# Configure share=on on the guest memory backend for vhost-user.
```

With a built MINIX guest, use:
```sh
mkdir -p /mnt/vfs
mount -r -t virtio_fs none /mnt/vfs
ls -l /mnt/vfs
cat /mnt/vfs/test-file
# Attempt a write (must fail), then:
umount /mnt/vfs
```
The opt-in i386 workflow `minix-i386-virtio-fs-qualification.yml`
uses the exact qualified CI 149 image (commit `91c434bb`), verifies
the raw image before and after the snapshot, and starts the packaged
virtiofsd with its namespace sandbox intact. The host exports only a
synthetic directory through a separately verified read-only bind mount;
no user files, links or network are exposed. QEMU attaches modern-only
VirtIO-FS and shared 512 MiB guest RAM. Two guest mount/unmount cycles
require directory and nested-file lookup, whole-file comparison of
a multi-page reference, rejected ordinary write and mkdir, detachment,
two actual driver mount receipts, unchanged export contents and raw disk.
The first real guest run (VirtIO-FS CI 1) reached the modern PCI
transport and failed at mount with EPROTO. Its virtiofsd 1.10.0 offers
FUSE 7.38; the old client rejected any reply above 7.31. Per the
[FUSE version negotiation rules](https://linux.googlesource.com/linux/kernel/git/torvalds/linux/+/refs/heads/master/include/uapi/linux/fuse.h),
the lower supported minor is selected instead. The fixed client
continues to request no optional flags and rejects an unsolicited flag,
incompatible version, invalid response length or identity. Regression
tests reproduce the old refusal with a 7.38 peer and exercise both 7.31
and lower 7.27 negotiation without changing file-access policies.

Use `[minix-virtio-fs-fresh]` on develop for the clean i386 image build
and real guest test of these production changes. The historical
`[minix-virtio-fs]` fixture uses the older image and does not qualify
the new driver. A corrected guest result remains pending.

```sh
sh releasetools/test_virtio_fs_core.sh
sh releasetools/test_virtio_fs_service.sh
VIRTIO_FS_UBSAN=1 sh releasetools/test_virtio_fs_service.sh
```

The test exercises the actual VFS callback source against a strict
host FUSE wire peer, including 64-bit inodes, lookup counts,
high-priority forget, open/release, read and directory cookies,
malformed data/completion, timeout, reset and remount. The source
compiles under actual MINIX headers for i386 UP/SMP and AMD64 56/120.
These are not actual guest/device/daemon tests.

### VirtIO input service (guest qualification pending)

The opt-in `virtio_input` user driver attaches modern VirtIO PCI input
(device 18) using common split queues: receive events and status
output. `instance=N` selects a PCI instance, with one service per
device. It reads capability bitmaps and absolute axis ranges, posts
up to 32 real receive DMA descriptors, and translates advertised
Linux input codes to MINIX inputdriver USB HID events. The existing
input server retains ownership of device IDs, keyboard/TTY routing,
and input character devices. Keyboard keys (including modifiers and
repeat), mouse buttons, signed relative X/Y and wheel, and absolute
X/Y projected to 0..65535 are supported. Advertised keyboard LEDs
use status completions. Invalid lengths or status timeout cause a
reset before DMA buffers are freed; pressed keys/buttons are released
on SYN_DROPPED or shutdown. Unrecognized/unadvertised codes, invalid
axis values and unsupported multitouch/consumer devices are not
forwarded. A bounded periodic queue poll backs up INTx.

For guest qualification attach distinct QEMU devices, in instance
order, for example:

```sh
-device virtio-keyboard-pci,disable-legacy=on
-device virtio-mouse-pci,disable-legacy=on
-device virtio-tablet-pci,disable-legacy=on
```

With a built MINIX guest, start separate services (the instance
number is the PCI enumeration order, which must be checked):
```sh
minix-service up /service/virtio_input -label viokbd -args instance=0
minix-service up /service/virtio_input -label viomouse -args instance=1
minix-service up /service/virtio_input -label viotablet -args instance=2
```
Verify actual key press/release and modifier behavior via TTY,
relative and absolute HID records on the configured input mouse
device, LED changes and a service stop/start. The existing PS/2
driver is retained. The guest procedure is **not run**, and full
native service linking/real input server and physical DMA are
unqualified.

```sh
sh releasetools/test_virtio_input_core.sh
sh releasetools/test_virtio_input_service.sh
VIRTIO_INPUT_UBSAN=1 sh releasetools/test_virtio_input_service.sh
```
The strict host fixture runs actual callbacks with keyboard, mouse,
and tablet capabilities, fragmented availability of receive slots,
repeat, drop recovery, negative relative deltas, absolute endpoints,
LED status, malformed completion and timeout/reset. Actual source
objects build for i386 UP/SMP and AMD64 56/120.

### VirtIO GPU 2D framebuffer (guest qualification pending)

The optional `virtio_gpu` character service uses modern VirtIO PCI
(device 16) with the existing split-queue transport. It discovers an
enabled scanout, creates a B8G8R8X8 32-bit resource, attaches private
physical backing, transfers dirty rows to the host, sets the scanout
and flushes the image. MINIX framebuffer read/write and
FBIOGET/PUT_VSCREENINFO, FBIOGET_FSCREENINFO and zero-offset
FBIOPAN_DISPLAY operate through grants. Mode changes allocate a
replacement resource before switching; allocation failure retains the
old mode. Fenced commands verify completion before detach/unref or
DMA backing release. A timeout, error or malformed fence resets the
device before either resource is freed. The profile is one scanout,
up to 2048 pixels per dimension and 8 MiB backing, with no mmap of DMA
memory, panning, 3D, hardware cursor, or automatic hotplug mode
switching. Existing framebuffer major 19 is used only when manually
activating this service on i386; the original framebuffer driver is
not replaced for other architectures.

Add a modern 2D GPU to the QEMU guest:
```sh
-device virtio-gpu-pci,disable-legacy=on
```
In the built MINIX guest, with a graphical QEMU display selected:
```sh
# If not already present:
mknod /dev/fb0 c 19 0
chmod 600 /dev/fb0
minix-service up /service/virtio_gpu -dev /dev/fb0
# Copy releasetools/virtio_gpu_guest_probe.c into the guest:
cc -o /tmp/gpu-probe virtio_gpu_guest_probe.c
/tmp/gpu-probe /dev/fb0
minix-service down virtio_gpu
```
The probe requests 800x600, writes three color bands, checks exact
guest readback and issues a full flush. Verify that the actual QEMU
window shows red/green/blue bands. Repeat mode changes and shutdown;
the probe source compiles but has **not run in a guest**, and the
native service link/actual scanout remain unqualified.

```sh
sh releasetools/test_virtio_gpu_core.sh
sh releasetools/test_virtio_gpu_service.sh
VIRTIO_GPU_UBSAN=1 sh releasetools/test_virtio_gpu_service.sh
```
The actual source is exercised against a host GPU wire peer that
copies real pixel bytes on transfer and checks flush, fences, mode
replacement, allocation and grant refusal, detach/unref and reset
before freeing backing. The service and guest probe compile to
ELF32 i386 UP/SMP and ELF64 AMD64 56/120.

### VirtIO sound PCM service (guest qualification pending)

The optional `virtio_snd` character service uses modern VirtIO PCI
(device 25) and all four existing split queues (control, event,
playback TX, capture RX). It obtains stream capabilities and picks
one supported output/input stream, requests signed 16-bit
little-endian PCM at 48 kHz, mono or stereo as supported, and
implements actual PCM_SET_PARAMS, PREPARE, START, STOP and RELEASE
and full-period message DMA. No shared-memory or optional PCM feature
is negotiated. One blocking audio client uses the existing minor-0
`/dev/audio` ABI; supported DSP ioctls include rate, stereo, size,
bits, sign, max fragment, reset, pause and resume. The fixed period is
3840 bytes; short aligned playback is padded with silence, capture
retains completed unused bytes for the next read. Unsupported
formats and non-frame-aligned sizes are rejected; nonblocking writes
or capture cache misses return EAGAIN. Capture is not started on a
write-only open. Mixer, real-time streaming/latency guarantee, DSP
free-buffer/sample queries, and compressed audio are not provided.
STOP precedes RELEASE on close; an XRUN event triggers recovery on
next period. Malformed results, grant errors and timeouts never
publish unvalidated input; DMA storage is freed only after reset.

For actual qualification, attach a modern QEMU sound device with
a configured, authorized host audio backend supporting playback and
capture:
```sh
# Use the host audio backend selected for the test:
-audiodev <backend>,id=audio0
-device virtio-snd-pci,audiodev=audio0,streams=2,disable-legacy=on
```
In the guest (ensure no competing driver owns audio major 13):
```sh
# If /dev/audio does not already exist:
mknod /dev/audio c 13 0
chmod 600 /dev/audio
minix-service up /service/virtio_snd -dev /dev/audio
# Using a user-supplied 48 kHz signed 16-bit stereo raw PCM test file:
dd if=sample.raw of=/dev/audio bs=3840
# Using an explicitly authorized test input source:
dd if=/dev/audio of=/tmp/capture.raw bs=3840 count=50
minix-service down virtio_snd
```
Check host playback/capture channels and sample bytes, both stream
directions, STOP/RELEASE, and repeated start/stop. The real QEMU
backend and native service link are **not tested** here; this is a
blocking initial driver, not a low-latency production sound engine.

```sh
sh releasetools/test_virtio_snd_core.sh
sh releasetools/test_virtio_snd_service.sh
VIRTIO_SND_UBSAN=1 sh releasetools/test_virtio_snd_service.sh
```
The host test runs the actual source with a strict wire peer and
validates PCM data bytes, TX/RX direction, capture caching, XRUN,
control state, grant failures, malformed events/status and timeout
reset. Service objects compile for i386 UP/SMP and AMD64 56/120.

## Device-series qualification and remaining ownership blockers

At the eight-service integration checkpoint, the actual RNG, console,
SCSI, 9P, FS, input, GPU and sound callback sources have passed the
host transport fixtures (normal and UBSan) and target-object builds
for i386 UP/SMP and AMD64 IPC 56/120. GCC `-fanalyzer` with the i386
MINIX headers and warnings-as-errors reported no diagnostics on these
eight service sources (too-complex diagnostics omitted). Existing
Block/Network host regressions, PCI/modern transport and lifecycle
tests, all eleven CPU-only cores, ELF status checks, and existing VM
DMA lease registry tests were also exercised. The i386 lease wrapper
compile/link fixture passes after preserving the selected IPC header
overlay; executing the i386 fixture is unavailable on the current
host. None of these are actual guest/device qualification.

The optional CI `virtio_devices` input adds real RNG, SCSI and 9P
probes to the existing legacy/modern VirtIO runtime lanes. It verifies
the newly linked service executables during the native release build,
and requires the three independent guest result markers. The SCSI
drive is disposable and checked byte-for-byte on the host after QEMU
exits; 9P uses a temporary isolated read-only export and verifies that
writes and link traversal fail. The candidate branch
`draft/i386-virtio-devices-20261230` requests this focused CI only
on commit messages containing `[minix-virtio-devices]`. Normal pushes
on that branch do not launch the build job. Guest qualification is
pending until CI reports actual results; the console, FS, input, GPU,
and sound still require their separate real backend tests.

### Common VM physical ownership prerequisite (implemented; disabled)

The VM-private allocator-integrated registry in
[`PHYS-OWNERSHIP.md`](../../minix/servers/vm/PHYS-OWNERSHIP.md)
now provides bound service/BDF/incarnation identities, positively
authorized external aperture records, one-shot operation permits and
quarantine on ambiguous outcomes. It modifies the real free bitmap and
blocks overlapping ordinary physical mappings and generic frees.
There is no public VM IPC call or additional mapping privilege.

* **Balloon:** reserve ordinary free RAM in VM, fence and scrub before
  PFN submission, keep it exclusively held until verified deflation,
  scrub before returning to the allocator.
* **Memory:** admit a trusted, previously reserved block only after
  verified PLUG and scrub; withdraw all free pages before UNPLUG,
  refuse allocated or pinned pages, require range fencing, roll back on
  definite NACK. If the owner disappears, freeze all its online ranges
  so even later frees cannot make those frames allocatable.
* **Persistent Memory:** separately authorized permanent reservation,
  bounded VM-internal physical copy, dirty/flush lifecycle with
  independent CPU cache writeback proof. PMEM is never ordinary RAM
  and is not scrubbed on registration, write or flush.

```sh
sh releasetools/test_vm_phys_owner.sh
```

This links actual VM allocator/registry/mapping/ACL sources and compiles
i386 UP/SMP plus AMD64 IPC 56/120; the host fixture and UBSan check
ownership transitions, failures, aliases and subsequent allocations.
The actual hardware paths remain disabled. The missing trusted PCI/RS
reservation broker, positive platform aperture source, DMA/CPU fence
and crash/recovery qualification must be implemented before wiring
device IPC or claiming guest operation. The present allocator retains
its 4-GiB physical limit on both architectures, and hot removal does not
migrate live pages. No new driver functionality is claimed.

### Integrated i386 qualification (2026-12-30)

The device branch includes the prior i386 VirtIO Block span-mapping
candidate. CI #130 stopped in the freestanding VM ownership fixture
before the release build: the fortified string call macros expanded
inside two fixture function definitions. Define those fixture functions
with parenthesized names, retaining fortified call handling, production
VM code and all existing checks. The unmodified fixture passes on an
unfortified host but fails with fortification enabled; the corrected
fixture passes in both modes (ELF32 compile/link; ELF64 execution and
UBSan). The eight service host fixtures and their target-object checks
pass. The experimental ownership broker/hardware activation remains
disabled, and no new service is considered guest-qualified until the
actual selected runtime checks complete.

### Native service link qualification (2026-12-30)

[Full i386 CI #131](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52738519596)
passed host preflight and the cross-toolchain, then stopped at the native
random service link. The existing NetBSD `explicit_memset` implementation
was absent from the shared minimal C library used by MINIX services. Add
its original common source to the libminc production object manifest,
including the bitcode graph; do not remove or replace the deliberate
clearing calls. The new host preflight builds the real object from the
production libminc recipe and requires symbol resolution for random,
VirtIO RNG and VirtIO SCSI target objects on both data models. It executes
only a normal local buffer clearing fixture, not a guest device. Full
release and guest qualification are still required.

### i386 CI #142: initial 9P filesystem status

Both QEMU transports completed the normal SCSI guest write/read comparison
and service shutdown. Both 9P services attached the isolated export, but VFS
returned ENOSYS from mount: after successful READSUPER, VFS requires STATVFS,
and the service table lacked that callback. Implement the standard callback
using the existing VTreeFS convention, adding read-only and no-truncation
flags and the name limit. Host filesystem capacity is not disclosed; unknown
counts remain zero in the existing zero-initialized fsdriver result. No new
wire request, mount authority or mutation is added. The host fixture exercises
the registered callback before, during and after mounts and verifies no RPC is
issued. Full guest mount/read/unmount and independent scratch persistence
remain required; network timeouts are a separate unresolved issue.

### i386 stable #145 and input service lifecycle

[Full i386 CI #145](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52928758711)
completed all 25 jobs with no skipped job. Both legacy and modern VirtIO
Block/Network and RNG/SCSI/9P scopes passed real QEMU operation, including
the verified isolated SCSI scratch image and two read-only 9P cycles.
The existing BIOS/UEFI, USB and SATA installation, reinstall, SMP and
extended tests also passed. The stable revision is the tested commit
`7c4283b5`; the remaining console/input/GPU/sound/FS service source
and host tests do not establish guest hardware operation.

In the next input service candidate, the capability bitmaps, axis
metadata, device-type flags and dropped-frame state are cleared after
normal device cleanup and before the next capability negotiation.
Previously the host fixture reset part of this state itself, masking
stale types in subsequent initializations. Remove that fixture reset;
the real service now passes consecutive keyboard, mouse, tablet,
wheel-only and no-capability cases and a fresh keyboard after cleanup.
An advertised relative wheel alone is a supported pointer capability,
consistent with the existing wheel event translation. Unadvertised axis
events are still ignored. No device permissions, queue ownership rules
or input routing changes are made. The host peer and target object
checks are not a real QEMU input session.

### Sound format reapplication

Reapplying the current valid mono/stereo format is a no-op, consistent
with the fixed-format rate and sample-size setters. Previously this
ordinary ioctl stopped both PCM streams and discarded unread capture
bytes. A genuine channel change still stops and releases both streams
before changing the format; unsupported channel requests remain refused.
The actual service host peer verifies continued playback, exact cached
capture readback without another period and normal mono reconfiguration.
The sh and Bash normal/UBSan tests and ELF32 UP/SMP and ELF64 IPC56/120
object checks passed; no QEMU audio device has been qualified by this test.

### VirtIO-FS mount status

The read-only FUSE service needs the same standard STATVFS callback as
the 9P service: VFS requests it after successful READSUPER, and
libfsdriver otherwise returns ENOSYS. Report the local read-only and
no-truncation flags and name limit; unknown capacity counts remain zero.
No host-statistics RPC, extra access or mutation is introduced. The
ordinary host peer checks the registered callback before and after a
mount, during a live session and following an existing transport stop,
without issuing a request to the host. Normal and UBSan tests pass in
sh and Bash, and the actual ELF32 UP/SMP and ELF64 IPC56/120 objects
compile. Actual VirtIO-FS guest mounting remains unqualified.

The source inventory gate covers every native fsdriver mount table in
the filesystem and support-library trees. Nine ordinary tables register
STATVFS (MFS, EXT2, ISOFS, PTYFS, 9P, VirtIO-FS, PUFFS, SFFS and
VTreeFS). ProcFS, HGFS and VBFS use the corresponding common tables.
The sole PFS exception is deliberate: VFS has a separate READSUPER-only
internal pipe mount and excludes PFS from reported filesystem statistics.
The preflight fails for a missing or null ordinary callback and runs
before the real service fixtures. PUFFS and SFFS still require a usable
backend; static registration does not qualify every filesystem at runtime.

### Isolated guest console qualification

The optional VirtIO Console service and native `vconsole-tty` adapter
have host relay/object tests. A separate opt-in guest qualification now
uses the exact qualified i386 CI #146 boot image, restored with its raw
SHA-256 inventory, rather than starting another full release build.
The selected legacy/modern VirtIO block snapshot attaches an independent
private VirtIO console socket, no network or exported host filesystem.
The guest checks the installed adapter, creates a disposable device,
starts the service and adapter twice, waits for actual PTY readiness,
and echoes a distinct response to an independent host challenge.
The host requires an exact complete response, not the echoed challenge,
before marking progress. Both clean shutdown cycles and service ready
markers are mandatory. The boot image is verified unchanged after QEMU.

The new workflow only runs on `tests/i386-virtio-console-qualification-*`.
It verifies the exact source run and SHA, and independently tests both
transports. It is not a new required lane in the existing full i386
matrix. The first run reuses the already-qualified image and does not
test a new production driver build. Local ordinary command/receipt
models (including a real private socket pair), argument guards and
workflow syntax pass; no actual guest qualification is claimed until
the selected remote jobs complete.

The initial isolated CI #1 reached real guest login and verified the first
independent console/PTY round trip in both PCI modes. It failed at the
stop step: the guest shell reported the asynchronous parenthesized job
as terminated, so `wait` prevented the remaining cleanup. The probe now
starts the executable directly as a simple asynchronous command and
restores the parent shell's umask. The captured PID must be the actual
adapter; the exit-status-zero requirement and service cleanup remain.
The ordinary host fixture independently checks PID identity, private
output permissions and successful SIGTERM/wait. The second guest cycle
and complete qualification remain pending.

### Modern Input configuration and fresh-image keyboard qualification

The first isolated modern keyboard boot of the CI #146 reference image
identified a configuration-interface mismatch before the input service
became ready. The transport now has a typed initialization-only Input
query for the existing verified device configuration region. It selects
only supported capability/axis queries, reads the defined field widths
and declared payload, checks coherent snapshots, and publishes output
only on success. General modern device-specific writes remain refused.
The ordinary transport and service fixtures check status, field widths,
errors and cleanup without accessing physical devices.

The opt-in `[minix-virtio-input-fresh]` develop CI marker (or the explicit
`virtio_keyboard` workflow-dispatch input) builds a fresh i386 image,
disables cached-image restore, and exercises the modern keyboard in the
same run's verified UEFI fixture after the normal boot test. It requires
both private press/release captures and a clean service restart, and
rechecks the original raw image checksums. The previous historical CI
#146 reference is not reused as evidence of this repair. Guest
qualification remains pending the actual successful run.

CI #148 confirmed that a real QEMU modern keyboard now reaches its ready
announcement (32 event slots); the initial LED synchronization then caused
repeated service resets before key capture. The QEMU 8.2.2 status handler
reports the fixed eight-byte device-read-only event as consumed, whereas the
previous MINIX status completion expected only zero bytes written. Accept
exactly zero or eight for the matching LED status cookie; neither length is
used for data access. The receive queue length, cookie, timeout and fault
handling remain unchanged. The actual service host regression fails before
this fix on ordinary eight-byte LED completion and passes after it, including
three successive LED updates in each convention, ordinary key events,
invalid lengths/cookies, clean stop and restart. Real guest key capture
remains a separate acceptance gate.

### Independent modern relative mouse guest qualification

CI #149 verified two private modern keyboard press/release captures and a
clean service restart in its actual UEFI HDD guest. The next qualification
reuses that exact freshly built CI fixture only after the source run's
successful conclusion (all ten selected jobs, including packaging, passed)
and exact SHA have been verified. The optional
`[minix-virtio-mouse]` marker on develop (or `profile=mouse` in the input
workflow) avoids another full build; the packaged source artifact must
still exist, and gzip integrity and the exact raw SHA-256 are required.

Use `--virtio --virtio-modern --virtio-mouse` on a standalone disposable
HDD snapshot. A single modern VirtIO relative mouse is attached, without
additional network or host exports. Two independent starts must identify
exactly one newly available individual `/dev/mouseN`, complete the fixed
private QEMU movement/left-button vector and capture exactly four 20-byte
ABI records (signed X/Y, press/release, matching device ID and flags) on
each start. Both instances must close, stop and return to the original
node inventory. The source boot image is verified unchanged afterwards.
The host receipt tests reject incomplete, wrong-device or reordered
records, invalid nodes and failed monitor replies. The actual QEMU mouse
qualification passed CI 2; wheel and physical hardware remain unqualified.
No production authorization or driver behavior changes.

### Independent modern absolute tablet qualification

The relative mouse qualification completed successfully in QEMU CI 2.
The opt-in `[minix-virtio-tablet]` marker (or workflow `profile=tablet`)
reuses the exact qualified CI 149 image and verifies the raw SHA-256
before and after the test. `--virtio --virtio-modern --virtio-tablet`
attaches one modern-only VirtIO tablet to an isolated HDD snapshot.
Two fixed QEMU vectors in 0..32767 must produce MINIX coordinates in
0..65535: (0,65535) and (32768,16384), plus a left-button press/release.
Each cycle requires one new `/dev/mouseN`, exactly four complete
20-byte records, identity and absolute flags, and restoration of the
original node inventory after stopping the service. No driver or
authorization changes; actual QEMU tablet qualification is still
pending. Wheel, multitouch and physical hardware are not qualified.

### Console qualification on the permanent development branch

The console/PTY plan is now explicitly selectable with
`[minix-virtio-console]` on `develop` when its workflow or probe changes,
or manually on that branch. It no longer needs a temporary test branch
or another full i386 build. The selected fixture is the successful
CI #161 (run 53164509373, source 5d2450debc6ed7b9ed124d17fb6244a109482ef6),
artifact 18414664253, with exact published digest
`sha256:f7aad482840d5ef9826420b847db340507a1e0e901a22b355a777e0bfff28328`.
Both transports must pass the unchanged two-round-trip and clean
service/PTY restart requirements, with the original raw image SHA-256
verified before and after the private snapshot. This is a staged
hosted qualification of an already built i386 image, not evidence that
the two guest cycles have passed. Driver, authorization and AMD64
behavior are unchanged.

### Verified native device results and wheel qualification

The previous guest results were rechecked against their actual job
receipts: modern absolute tablet CI #3 (run 53104505551) completed both
private captures and cleanup; sound CI #1 (run 53150588623) completed
both PCM playback/capture cycles and clean restart; i386 CI #156
(run 53143322791) completed two private read-only VirtIO-FS
mount/read/metadata/unmount cycles. Console CI #3 (run 53191353900)
passed both legacy and modern jobs, each with two actual guest console
and PTY exchanges and clean restart/cleanup and verified unchanged
raw image. These are QEMU guests, not physical hardware tests.

The next isolated modern relative mouse qualification extends each
previous movement/button vector with a single ordinary wheel movement
(up on the first start, down on the second). QEMU 8.2.2's
[virtio-input-hid implementation](https://github.com/qemu/qemu/blob/v8.2.2/hw/input/virtio-input-hid.c)
reports one signed relative wheel event on a wheel press; the existing
MINIX driver translates the REL_WHEEL event to HID General Desktop
Wheel (0x38). Require five complete records per mouse start, with
original movement/button values, exact device identity, signed wheel
value and relative flag, then unchanged close/stop/node inventory.
The tablet qualification remains four records. The mouse lane now
reuses exact CI161 image source and published artifact digest used by
the successful Console lanes, with gzip and unchanged raw hash checks.
The actual wheel guest CI #9 (run 53198757761, job 164740809207)
confirmed both signed wheel captures and clean restart after actual login;
the raw source image remained unchanged. The shared input QMP host tests
now also verify ordinary fragmented and coalesced JSON/CRLF streams and
local anonymous socketpair exchange for keyboard, mouse and tablet.
All 14 host tests pass; no physical hardware or new driver/authorization
change is claimed.

### Repeated console exchange within one service lifetime

The next targeted console qualification requires four distinct guest/PTY
round trips, two per live adapter start, including a line containing a
space. The second exchange checks that the original adapter remains live;
only after both exchanges does the existing clean stop/restart occur.
The seven host tests passed, including all four generated shell exchanges
through a real local PTY and a sequential private socketpair. The same
exact CI161 image and both transport lanes are retained; actual four-round
trip QEMU results are pending.

Console CI #4 (53220113294; legacy 164808450058, modern 164808450350)
qualified four private exchanges, two per service start, with all 18
console commands completed in each guest and the raw source unchanged.
The next GPU qualification transfers 2048 alternating red/blue or
green/yellow pixels using two 4096-byte writes and reads, crosses the
scanline at both supported resolutions and requires exact guest and full
scanout comparison. Six host tests passed; the new isolated FullHD guest
run remains pending.

GPU FullHD CI #5 (53224364039) verified actual login, two exact
1920x1080 captures with 2048 cross-row pixels, all 17 guest commands
and unchanged disk image. The next Sound qualification retains full
3840-byte PCM periods and adds six aligned 1280-byte transfers in both
directions per service start. Capture must match the exact 7680-byte
silent reference; both output files are cleaned up. Four host tests
passed; the actual QEMU run remains pending. The silent backend does
not verify audible physical output or the number of DMA periods.

Sound CI #6 (53225339154, job 164825516943) verified actual login,
all 19 commands, four partial 1280 × 6 transfers and unchanged source
image. The next VirtIO-FS qualification checks an exact 4096-byte read
at offset 3072, a nine-byte EOF tail and exact enumeration of 128 files
on both mounts. All existing read-only, metadata, unmount, export and
image checks remain. All six host tests passed, including a real
seekable anonymous file and independent shell references; the new QEMU
qualification remains pending.

VirtIO-FS CI #9 (53226692403) confirmed two mounts, nonzero offset
reads, short EOF and exact enumeration of 128 files, with unchanged
private export and image. The new 9P qualification adds the corresponding
ordinary operations for both transports and distinct same-name items in
nested directories. All five host tests passed; the actual 9P guest
qualification remains pending the full i386 run.

For one complete, cache-free qualification on the existing develop
branch, an explicit commit message combines `[minix-extended]`,
`[minix-clean]`, `[minix-virtio-devices]`, `[minix-network]`,
`[minix-virtio-input-fresh]` and `[minix-virtio-fs-fresh]`. The clean
marker applies only on develop. Routine commits still avoid a full run.

### VirtIO-FS independent open-file positions

The targeted modern-only VirtIO-FS lane now selects the exact successful
[i386 CI #169](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53228367020)
(27a9454a4bc0cb8eaa997a782528b5be90433d5d, all 25 jobs passed),
release artifact `18440424035` with published digest
`sha256:b51aa68e0d7b9b4a222a6bb8b18735734dcdc34e91a7e45d9f12cf07cb279757`.
The ordinary private export includes a regular empty file, a three-line
file and two distinct same-name items in nested directories. On each of
two read-only mounts, two separately opened descriptors of the same file
must both return the first line and then independently return the second;
closing the shell's descriptors and reopening must return all three lines
from the beginning. Reading the empty file must return zero bytes and the
two nested files must retain their respective content. The previous exact
block/offset/EOF/directory comparisons, both mount receipts, read-only host
export and original boot-image SHA-256 checks remain mandatory. Use the
existing develop marker `[minix-virtio-fs]` without a full release rebuild.
These are ordinary read-only guest checks; actual QEMU qualification of the
new operations is pending and no production driver changes are made.

VirtIO-FS CI #10 (job 164977980637, source 99df73b34294d69bb03ade63daf54177c0405a90)
passed actual login, all eight new receipts across the two read-only
mounts and the previous checks, with the original export and image
unchanged.

### VirtIO GPU nonzero-offset overwrites

The targeted modern GPU lane now reuses the same exact qualified CI169
artifact. After each prior 8192-byte transfer and guest comparison, a
4096-byte write at offset 4096 reverses the alternating pixel phase in
only the second half of the written region. The complete guest readback
and full actual QEMU RGB scanout must match the mixed-phase pattern,
including untouched black pixels beyond the region. At FullHD this
overwrite spans the first and second scanlines. Both service starts
and cleanup remain mandatory. The existing develop marker
`[minix-virtio-gpu-fullhd]` selects 1920x1080 without a new full build.
Actual offset overwrite qualification remains pending; production code,
device permissions and AMD64 are unchanged.

GPU FullHD CI #6 (53276313308, source 0278c2ac7f5a2119a9c7b45c8fc34fdc6edaf919)
passed both actual 1920x1080 offset-overwrite scanouts after login and
the existing cleanup checks.

### VirtIO Sound interleaved duplex PCM

The modern sound lane now pins the exact qualified CI169 release image.
The two previously proven full and partial PCM transfers remain. During
each service start an additional single read/write audio open must
complete a 3840-byte playback, three 1280-byte capture reads, three
1280-byte playback writes and a 3840-byte capture read, in that order.
No intervening audio close or service restart is permitted. Closing the
descriptor must leave exactly 7680 captured bytes matching the silent
reference; all temporary files and the service are then removed.
The existing develop marker `[minix-virtio-snd]` selects this standalone
test without a new full build. The host model uses a private socketpair
for the two ordered round trips; actual duplex QEMU qualification is
pending. The silent backend does not qualify audible output, simultaneous
hardware processing or DMA period counts. No production code, device
permissions or AMD64 behavior is changed.
