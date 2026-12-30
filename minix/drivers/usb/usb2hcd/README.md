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
devices. No DMA queue, IRQ handler, device enumeration, hub/USB storage data
plane or HID transport is enabled. Stage 1 alone does not route companions;
the selected-port experiment of stage 2 is below.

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

## Stage 2: selected root-port reset and companion handoff

The second stage extends the explicit laboratory controller reset with
a one-based selected PCI root-hub port. The service has a strict opt-in
argument combination: `require=both reset=1 controller=dddd port=N`
where `dddd` is the four-digit Intel PCI product ID. It refuses ambiguous
duplicate product instances, multiple EHCI controllers, incomplete
companion topology, bad ports, invalid BARs or conflicting reservations
before controller reset; each permitted device is reserved once. Topology
qualification is presently limited to the Eee PC ICH7 and the controlled
single-EHCI QEMU arrangement. This does not discover a generalized
root-hub/companion topology, and must not be used on essential USB devices.

After both EHCI and all companions are quiesced, the selected port
can be powered where the EHCI implements individual port power, sampled
for a stable connected state (100 ms), reset for 50 ms, then confirmed
enabled after the recovery interval. UHCI reports low/full-speed;
EHCI reports high-speed or routes a low/full-speed device to its
companion and reports **requires companion UHCI**, not an EHCI reset
pass. The latter is an intentionally nonzero service result. There is no
USB address assignment transaction: a successful bus reset puts the
device at its default address zero, and this stage does not send anything
to that address. No DMA queue, bus mastering, IRQ registration or
data transfer is enabled.

A successful root-port test leaves the selected device reset/enabled
and the host controller halted, with interrupts disabled. EHCI Configure
Flag routes the ports to EHCI during this opt-in experiment; a low/full
speed handoff leaves owner routing on the selected port with the companion.
Other configured controllers were reset deliberately as part of the test.
Failed reset tries to deassert reset, disable the port, restore temporary
power and Configure Flag, and reports cleanup errors. Controller
startup and automatic service restart remain inspection-only unless
controller reset was explicitly requested on a fresh startup. Native
root/media operation is still unsupported.

For a **newly built** IDE-boot BIOS image with this stage, use an isolated
QEMU system with one ICH9 EHCI and all three companion functions.
Attach a disposable USB medium, for high-speed device detection only;
no USB block I/O is performed. Keep the system's console on PS/2:

```sh
truncate -s 16M usb-probe.img
qemu-system-i386 -machine pc,usb=off -cpu n270 -m 2048 -smp 1 \
  -snapshot -drive file=minix_x86.img,format=raw,if=ide \
  -device ich9-usb-ehci1,id=ehci \
  -device ich9-usb-uhci1,masterbus=ehci.0,firstport=0 \
  -device ich9-usb-uhci2,masterbus=ehci.0,firstport=2 \
  -device ich9-usb-uhci3,masterbus=ehci.0,firstport=4 \
  -drive if=none,id=probe,file=usb-probe.img,format=raw,readonly=on \
  -device usb-storage,bus=ehci.0,port=1,drive=probe \
  -nic none -boot c
```

Inside the guest, inspect first and verify the actual PCI IDs and port
topology. Then perform the independent explicit root-port test:

```sh
minix-service up /service/usb2hcd -config /etc/system.conf.d/usb2hcd -args 'require=both'
minix-service down usb2hcd
minix-service up /service/usb2hcd -config /etc/system.conf.d/usb2hcd -args 'require=both reset=1 controller=293a port=1'
minix-service down usb2hcd
```

Expected high-speed acceptance is a successful startup and
`port=1 reset result=ok speed=high`. If the fixture's PCI product is not
`293a`, or its port number differs, stop and inspect before choosing any
alternative. For UHCI qualification, use a separate fresh guest with
a USB low/full-speed peripheral on the corresponding companion, e.g.
`usb-kbd`, while keeping the console on PS/2. Target `controller=2934
port=1` only if inspection confirms that is the actual first UHCI
function for the chosen port. Expect `speed=low` or `speed=full`.
Do not reuse the previous guest's test state.

`sh releasetools/test_usb2hcd.sh` now additionally exercises the actual
root-port primitive and service option parser using a register fixture:
strict opt-in arguments, firmware ownership checks, W1C safety,
power/debounce/reset timing, speed, companion ownership, refusal and
cleanup. QEMU guest/hardware results remain pending. The next implementation
stage will allocate DMA-safe empty schedules, test start/stop, and only
then submit a control transfer for obtaining the first device descriptor
and assigning an address.

## Stage 3: EHCI endpoint-zero control queue preparation (DMA disabled)

This stage constructs native EHCI hardware layouts for the standard
high-speed endpoint-zero GET_DESCRIPTOR (18-byte device descriptor) and
SET_ADDRESS request. The async queue head is self-linked, the setup,
optional IN and opposite-direction status qTDs have explicit data
toggles and terminating links, and a short IN routes to status. The
completion decoder rejects active or errored qTDs, residual lengths and
invalid device descriptor length/type/max-packet fields. SET_ADDRESS is
only constructed for address zero and a new address 1–127; the caller
must wait for completion of its status phase before using the new
address and honor the USB address recovery interval. There is no
address transition in this release.

The only newly exposed service option is a **preparation** test in the
same disposable QEMU guest as stage 2, using an EHCI high-speed port
only. A fresh explicit start is required:

```sh
minix-service up /service/usb2hcd -config /etc/system.conf.d/usb2hcd -args 'require=both reset=1 controller=293a port=1 prepare=descriptor'
minix-service down usb2hcd
```

As before inspect the IDs and port before choosing them and do not test
on a necessary USB device. Run this in a fresh guest rather than reusing
the stage-2 reset state. The service allocates one contiguous 4 KiB
page, checks its 32-bit physical address and alignment, re-reads halted
controller state, disabled schedules, interrupts and PCI bus master,
and checks the uniquely enabled EHCI device on the selected port.
It builds the GET_DESCRIPTOR queue in that page and releases it
without writing any queue address into hardware or enabling DMA.
The expected line is:

```text
usb2hcd: EHCI GET_DESCRIPTOR queue prepared; DMA activation blocked (no persistent lease)
```

This is not a successful USB transaction. The completion decoder and
SET_ADDRESS construction are exercised only by host C fixtures, not
device responses. UHCI data transfers, address assignment on a live
device, IRQ operation, USB storage and HID still are not implemented.
No guest QEMU runtime or physical test is claimed.

### Required system change before starting any DMA

The current MINIX tree cannot guarantee that controller-owned pages
remain allocated if the driver dies before it can quiesce hardware:

* `minix/lib/libsys/alloc_util.c`: `alloc_contig` maps ordinary
  process-owned contiguous pages and obtains the physical address with
  `sys_umap`; `free_contig` unmaps them.
* `minix/servers/vm/exit.c`: `do_exit` calls `free_proc`, which
  releases all process mappings. The older VM_ADDDMA/DELDMA/GETDMA
  message numbers and declarations are present, but no matching
  VM CALLMAP/handlers exist.
* `minix/drivers/bus/pci/pci.c`: `_pci_release` clears the owner's
  reservation flag without disabling bus mastering; RS cleanup calls
  `pci_del_acl` only during service cleanup, not as a VM page-free fence.

A bounded normal stop in driver code alone cannot close this death
race. The minimum follow-up should introduce a device-bound DMA lease
with VM-owned pinned pages (or an equivalent separate persistent owner),
not merely an ordinary contiguous process mapping. Only a service with
a valid exclusive PCI reservation may create a lease. Record endpoint
generation, PCI device identity, physical span and state. Preserve
physical allocation on exit, restart or live-update independently of
the original virtual mapping. Restrict mappings to the lease owner and
prevent duplicate ownership. PCI/RS cleanup must block new ownership
before quiescence and revoke MASTER in PCI command with readback, fence
outstanding DMA using the device's stop/reset-confirmation mechanism,
then VM may release the lease. A failed reset, hot-unplug ambiguity
or unreadable config must leave the lease quarantined instead of
allowing address reuse; don't free pages merely because the owner
endpoint disappears. Lock ordering and synchronous IPC must avoid
cycles among VM/PCI/RS/PM. Where an IOMMU is available, revoke/fence its
device mappings as well; do not make an IOMMU a requirement for ICH7.

Once the lease is implemented and independently tested for normal
teardown, forced owner death, name/endpoint reuse, failure to stop,
and subsequent RS restart, add actual async schedule submission:
verify the selected port and firmware ownership, write the queue
address with PCI MASTER still disabled, set up the required frame-list
and segment registers, ensure descriptor visibility, enable MASTER
with readback, then start RUN and async schedule. Poll bounded by a
monotonic deadline and check controller/port errors. On every exit
disable scheduling, verify async schedule inactive, halt and verify
HCHalted, revoke MASTER with readback and fence outstanding accesses;
only after that examine completion and release or rebuild the DMA
lease. If a stop proof fails, quarantine the lease and report failure.
A real QEMU USB device must return a valid descriptor and acknowledge
SET_ADDRESS before advancing to general enumeration or physical Eee
PC testing. Default and automatic RS restarts must stay non-invasive.

The completion decoder additionally verifies the original lease physical
address, device address and request against immutable QH/qTD links,
endpoint parameters, PIDs and setup packet bytes before interpreting
writeback tokens. A zero or unrelated page cannot masquerade as a
successful SET_ADDRESS. This does not distinguish an identical stale
submission by itself; the future lease/submit lifecycle must enforce
unique ownership and ensure quiescence.

## Stage 4: standard device metadata decoding

The standard device descriptor now has a controller-independent decoder:
it converts the complete 18-byte little-endian descriptor into native scalar
fields (USB/device revision, class/subclass/protocol, endpoint-zero packet
size, vendor/product, string indexes, and number of configurations).
It validates the declared descriptor type/length, nonzero configuration
count and the endpoint-zero packet size for low, full and high speed.
A failed decode leaves the caller's output unchanged. Strings and
configuration data are not fetched. EHCI GET_DESCRIPTOR completion calls
this decoder only after the existing submission and completion checks.
The decoder also prepares a common interface for a future UHCI control path.

Run `sh releasetools/test_usb2hcd.sh` to compile and exercise the real decoder
with ordinary synthetic descriptors for all three USB 2.0 speeds.
This stage is host-tested only: it does not activate DMA, submit a hardware
transfer, change startup/reset policy, assign an address, enumerate a live
device, or provide storage/HID functionality. The persistent DMA lifecycle
and real QEMU qualification remain prerequisites.

## Stage 5: standard configuration metadata

The controller-independent configuration decoder supports both the initial
nine-byte configuration-header response and the complete follow-up response.
It decodes the total length, interface count, configuration value, optional
string index, attributes and advertised bus power in mA. With the full byte
sequence it checks descriptor boundaries, counts distinct default interfaces
and counts endpoint descriptors for each alternate interface; class/vendor
specific descriptors stay opaque. It publishes only a successful summary.
The C fixtures cover an ordinary composite HID/mass-storage profile and an
idle/active alternate-interface profile. This is metadata inspection, not a
class-driver binder or full configuration semantic validator; endpoint speed
constraints and device policy must be checked later. No queued request or DMA,
SET_CONFIGURATION, live device access, automatic startup or class-driver
activation is added. QEMU and physical hardware qualification remain pending.

## Stage 6: interface and endpoint metadata lookup

Given the complete stable configuration response, the lookup helpers expose
scalar metadata for one exact interface number and alternate setting, and
its endpoint descriptors by zero-based index. Future class-service selection
can inspect the interface class/subclass/protocol and enumerate its advertised
endpoints without interpreting intervening class/vendor-specific descriptors.
The endpoint result includes address, raw attributes, raw wMaxPacketSize and
raw interval. The complete-stream check precedes lookup; absent entries return
a distinct not-found result, and unsuccessful lookup leaves output unchanged.

The ordinary fixture checks the separate HID interrupt endpoint and the two
mass-storage bulk endpoints, then locates an active alternate without selecting
it. This remains metadata only: no binding, speed-specific endpoint validation,
SET_INTERFACE/SET_CONFIGURATION, transfers, DMA or live device access are
added. The existing hardware restrictions remain in force.

## Stage 7: fixed HID boot-protocol metadata and reports

Boot-capable keyboard/mouse candidates are identified from the standard
interface metadata and one interrupt IN endpoint with adequate payload size.
An optional interrupt OUT endpoint is accepted but not used. This is a
candidate check, not protocol negotiation or speed-specific endpoint validation.
The controller-independent decoders accept only the standard eight-byte
keyboard and three-byte mouse boot reports from stable CPU-owned bytes, returning
raw modifiers/usages or buttons/signed movement. The keyboard error/status
usages do not produce a new decoded state. No translation to characters,
input event publication, key injection, LED commands, generic HID report
descriptors, SET_PROTOCOL, device access or DMA are added. Actual boot protocol
must be selected and verified by a future transport before using these helpers.

These fixed-format routines are independently implemented. The class/subclass/
protocol values were checked against NetBSD 11 pinned source
`654655e59c0a07a220db08a3e12954e2dd33b064:sys/dev/usb/usb.h`.
NetBSD's `ukbd.c`, `ums.c` and `uhidev.c` support a fuller HID framework;
their code was not transplanted. The existing MINIX ARM USB stack includes a
hub and mass-storage service, but no matching USB boot HID decoder in this tree.
The ordinary host fixture covers keyboard/mouse candidates, non-boot HID,
idle/held keyboard reports, device-reported rollover and signed mouse motion.

## Stage 8: SCSI-transparent Bulk-Only Transport metadata

A controller-independent candidate helper recognizes a SCSI-transparent
Bulk-Only Transport interface and its bulk IN/OUT endpoint pair. Link speed
and endpoint configuration still need qualification. The complete 13-byte
BOT command-status wrapper decoder checks its expected tag, requested-byte
residue bound and status, extracting scalar completion metadata from stable
CPU-owned bytes. A successful decode is not a successful command: passed,
command failed and phase-error status remain distinct. The data stage and
transport recovery are not implemented here.

The eight-byte READ CAPACITY(10) reply decoder obtains the last LBA and
logical block length, then calls the existing USB storage size policy in
`../usb_storage/storage_limits.h` for the native byte count. Non-512-byte logical
sectors and the READ CAPACITY(16) sentinel stay unsupported rather than
changing the ARM storage policy. The existing
`../usb_storage/bulk.h` supplies the BOT wire signature/status constants.
No ARM transport code is duplicated or changed. Class protocol constants
were checked against NetBSD 11 pinned `sys/dev/usb/usb.h` and `umass.c`
(commit `654655e59c0a07a220db08a3e12954e2dd33b064`).

The host fixtures cover ordinary full/high-speed endpoint metadata, all
defined command-status values, a 16 GiB 512-byte-sector capacity and the
existing geometry/RC10 limits. This remains metadata only: no CBW or SCSI
request issuance, media access, DMA, block-device registration, automatic
binding or writable storage.

## Stage 9: fixed, read-only SCSI metadata requests and identity response

The next pure helper serializes a complete 31-byte BOT command block into
CPU-owned memory for exactly two metadata commands: standard INQUIRY and
READ CAPACITY(10). The target LUN field is limited to the four-bit BOT field;
actual supported LUN discovery and command admission are future transport
work. The data direction is fixed to IN, unused CDB bytes are zero, and the
expected metadata length is explicit. It reuses the established ARM
`../usb_storage/scsi.h` opcode/length definitions and CDB setters, with
little-endian wrapper bytes written independently of native struct alignment.
The existing ARM driver and its transport remain unchanged.

A standard 36-byte INQUIRY response decoder provides peripheral type/
qualifier, removable flag, version/format and fixed-width identity fields.
Printable ASCII is retained and trailing padding spaces removed; no raw
device strings are logged. The complete response must include these fields.
The metadata decoder alone does not establish device readiness, media
availability, command success or compatibility. The existing capacity and
CSW helper policies stay in force.

Ordinary host fixtures verify the two CPU-only wrapper byte layouts and
standard identity fields. There is still no command submission, USB
enumeration, DMA, block registration, media reads or writes or automatic
binding of devices.

## Stage 10: external USB 2.0 hub metadata and port snapshots

A controller-independent helper decodes the complete external USB 2.0 hub
descriptor, including the port count, raw characteristics, power-on delay
in milliseconds, controller current in milliamps and both variable-length
bitmaps. The one-based port-removability query uses the descriptor's
DeviceRemovable bitmap without interpreting the deprecated power-control mask.
The fixed bitmap storage bounds metadata to the USB 2.0 255-port field; this
is not a claim that the current transport can operate such a hub.
The port inventory summarizes the advertised removable and permanently
attached ports across the bitmap. It is not a count of connected devices
or a statement about physical accessibility or power policy.

The four-byte USB 2.0 port-status response decoder returns status/change
words and connection/enable/suspend/overcurrent/reset/power indicators. It
derives low/full/high speed only for connected, enabled ports. An ordinary
snapshot alone does not establish a completed reset or downstream identity.
The existing ARM hub transport remains unchanged. The fixed wire layouts
were independently implemented and checked against the existing
`../usb_hub/usb_hub.c` and NetBSD 11 pinned `sys/dev/usb/usb.h`,
`sys/dev/usb/uhub.c` (commit
`654655e59c0a07a220db08a3e12954e2dd33b064`).

Host fixtures cover four- and eight-port descriptors, one-based removable
bits crossing a bitmap byte, low/full/high-speed port snapshots, reset,
suspend and disconnect. No class requests, port power or reset changes,
polling, IRQ, DMA, live downstream enumeration or automatic hub binding
are introduced.

## Stage 11: external hub notification endpoint and pending bitmap

A helper combines the decoded USB 2.0 hub device/class metadata and full
configuration to find the single interrupt IN endpoint candidate, checking
that the advertised packet payload can carry the declared hub/port bitmap.
The decoded device protocol distinguishes full-speed, high-speed
single-TT and high-speed multiple-TT metadata, not TT configuration.
The endpoint interval and packet fields remain subject to future speed
and transport qualification.

The read-only change-bitmap helper interprets a complete stable
CPU-owned notification snapshot: bit zero indicates hub status change,
and one-based bits identify ports whose status should be inspected later.
It exposes the count of pending ports and an individual-port query,
ignoring padding bits beyond the declared ports. It does not interpret
a notification as a connection, acknowledge change bits, poll, register
an IRQ or request a status. NetBSD 11 pinned `usb.h`/`uhub.c` were
checked for the class protocol and bitmap accounting; the existing
ARM transport remains unchanged. Ordinary host fixtures exercise a
high-speed hub endpoint candidate, hub-level and multiple-port
notification metadata including the second-byte port boundary, and
an idle snapshot. No transfer or device activation is introduced.

## Stage 12: standard HID class descriptor metadata within an interface

The new decoder handles the HID class descriptor itself (type 0x21),
not the report descriptor body. It obtains the advertised HID version,
country, mandatory report descriptor length and number of optional
physical descriptor entries from complete stable CPU-owned bytes. This
narrow standard layout expects the report entry first and optional physical
entries afterwards. It does not allocate or fetch any subordinate
descriptor, parse report items or deliver an input action.

The interface lookup first checks the complete configuration and exact
interface/alternate span; descriptor type 0x21 is interpreted only within a
HID-class interface, not in unrelated class interfaces. It preserves
output on failure, and duplicate matches are not taken as a selected
descriptor. Fixed wire definitions were independently implemented after
reviewing pinned NetBSD 11 `sys/dev/usb/usbhid.h` and
`sys/dev/usb/usbdi_util.c` (commit
`654655e59c0a07a220db08a3e12954e2dd33b064`). No code was transplanted.
Ordinary fixtures cover the standard HID descriptor within a composite
HID/storage configuration and an optional physical entry with a report
length above 255 bytes. No live HID requests, report-body parser, event
injection, IRQ, DMA, transfer or device activation is added.

## Stage 13: standard language and string metadata

Descriptor zero advertises LANGIDs; a nonzero string descriptor index
describes UTF-16LE text. The new pure decoders accept only a complete
CPU-owned descriptor and retain the language order or the Unicode scalar
sequence with an explicit count. Supplementary characters are represented
by one scalar, not two UTF-16 units. The count is authoritative, including
for empty text. The wire layout follows the existing NetBSD-derived
`minix/include/minix/usb_ch9.h`; the previous ARM USB implementation is
unchanged. No string fetch, language negotiation, string rendering or
logging, device addressing, DMA, IRQ, input action or transfer is added.
Ordinary fixtures cover English and Czech LANGIDs, Czech letters, a
supplementary character, empty text and the wire length boundary.

## Stage 14: standard dual-speed device metadata

A USB 2.0 device qualifier describes the opposite full/high-speed
configuration count and control endpoint packet size. The decoder shares
the device descriptor's packet-size rules, keeping the advertised speed
explicit and distinct from the current speed. Other-speed configuration
(type 7) summaries reuse the existing complete configuration validator;
the current-speed interface lookup still accepts only type 2.
The wire descriptor types correspond to the existing NetBSD-derived
`minix/include/minix/usb_ch9.h`. Ordinary fixtures cover both perspectives
of a dual-speed device and the opposite-speed bulk interface summary.
No real descriptor requests, speed changes, endpoint scheduling or
device activation are introduced.

## Stage 15: composite device function group metadata

The Interface Association Descriptor (IAD, type 11) groups contiguous
interface numbers into a single advertised function. The new lookup
returns the association covering an exact interface number from the
complete current-speed configuration. It checks all association ranges
and ordering without selecting alternate settings, assigning drivers or
changing the existing standalone interface lookup. A composite CDC
communication/data function plus separate HID interface fixture exercises
both associated members and the unassociated interface. The wire type
follows the existing NetBSD-derived `minix/include/minix/usb_ch9.h`.
No CDC protocol, network operation, HID activity, transfer or device
activation is added.

## Stage 16: read-only SCSI sense metadata

A failed BOT command can be described by a subsequent SCSI sense reply,
but a status wrapper alone does not establish a retry or recovery policy.
The portable sense decoder maps complete fixed- or descriptor-format
CPU-owned responses into current/deferred status, sense key, additional
sense code and qualifier. Fixed-format information is exposed only if
marked valid; descriptor extensions remain opaque. It shares the
existing USB storage fixed sense length, without changing its ARM path.
Normal fixtures cover absent removable medium, deferred medium-read
diagnostics and a descriptor-format media-change report. No request
generation, retry decision, reset, storage access, transfer, DMA or IRQ
activation is introduced.

## Stage 17: CDC ACM serial function descriptor metadata

A CDC Abstract Control Model communication interface advertises class
version, call management and ACM capabilities, and a Union relating the
control interface to a data interface. This narrow standard helper reads
one complete CPU-owned current-speed configuration and checks the exact
communication interface/alternate scope and single-member Union, with
the data interface's default alternate confirmed as CDC data class.
Capabilities are returned raw rather than interpreted as operating
instructions. Existing configurations without these descriptors remain
unclassified. The wire definitions were independently implemented after
reviewing pinned NetBSD 11 `sys/dev/usb/usbcdc.h`
(`654655e59c0a07a220db08a3e12954e2dd33b064`).
An ordinary USB serial control/data configuration fixture covers the
standard metadata; no serial device node, line control operation,
endpoint setup, data transfer, DMA, IRQ or hardware activation is added.

## Stage 18: CDC line-coding metadata

The seven-byte CDC line-coding data format is decoded from a complete
CPU-owned snapshot into a 32-bit baud value, whole/half stop-bit count,
parity mode and data-bit width. Stop-bit values are normalized as twice
the number of bits, without floating-point arithmetic; baud remains
informational and no device-specific accepted-rate policy is inferred.
Ordinary fixtures cover 9600 8N1, 115200 7E2 and a 1.5-stop-bit mode,
including explicit little-endian baud decoding. The wire values follow
the pinned NetBSD 11 `sys/dev/usb/usbcdc.h` reference
(`654655e59c0a07a220db08a3e12954e2dd33b064`).
The same production decoder is included in the independent ELF32/ELF64
class-core link comparison. No request serialization, line setting,
serial binding, device access, transfer, DMA or IRQ is added.

## Stage 19: CDC serial-state notification metadata

The standard ten-byte CDC SERIAL_STATE notification consists of an
eight-byte notification header and a two-byte status bitmap. The pure
decoder checks the complete CPU-owned snapshot and the expected
communication interface, then exposes the raw bitmap and its defined
carrier, break, ring and diagnostic status bits. It does not deliver a
serial event, set the line, acknowledge a notification or infer a
recovery action. Unknown bitmap bits remain raw metadata. Ordinary
fixtures cover a connected session, idle status, serial diagnostics and
an interface number other than zero. The wire values follow pinned
NetBSD 11 `sys/dev/usb/usbcdc.h`
(`654655e59c0a07a220db08a3e12954e2dd33b064`).
The same production decoder participates in the independent ELF32/ELF64
class-core link comparison. No live notification delivery, requests,
line control, transfer, DMA or IRQ is added.

## Stage 20: normalized boot HID keyboard snapshot metadata

The boot keyboard report decoder returns the six raw usage slots and
modifier bitmap. A separate pure normalization helper now accepts the
same CPU-owned snapshot, reuses the established boot report decoder,
omits empty slots, coalesces duplicate usages and sorts the remaining
values. Modifier bits remain separate; the helper keeps no previous
report, emits no input event and does not translate usages to characters.
Ordinary fixtures cover an idle report, two usages in different slot
orders, repeated usage, and six occupied slots. The existing rollover
status refusal is preserved, rather than inventing a partial snapshot.
No input delivery, device request, transfer, DMA or IRQ is added.

## Stage 21: normalized boot HID mouse snapshot metadata

The boot mouse report decoder already returns signed relative X/Y
displacements and the known three-button bitmap. The separate pure
snapshot helper preserves those values and provides an explicit count
of reported buttons and a mask for axes with nonzero displacement.
The metadata describes only one CPU-owned report; it does not accumulate
positions, compare button states, infer a gesture, translate or deliver
an input event. Ordinary fixtures cover two-axis, horizontal-only,
vertical-only, buttons-only and idle snapshots. The same established
report decoder validates input and preserves output on incomplete
reports. No device requests, input delivery, DMA, IRQ or transfer are
introduced.

## Stage 22: CDC Ethernet function descriptor metadata

The standard thirteen-byte CDC Ethernet networking functional
descriptor reports a string index for the MAC address, maximum segment
size, Ethernet statistics bitmap, raw multicast-filter capability field,
and power-filter count. The pure decoder reads these CPU-owned wire
fields; a complete current-speed configuration lookup restricts this
descriptor to the exact Ethernet Control Model communication interface.
It does not interpret filter fields as active settings, retrieve the MAC
string, select the data alternate, configure endpoints or bind a network
interface. The ordinary fixture describes a communication interface
and a data alternate pair with a conventional 1514-byte segment size.
Wire definitions were independently implemented after reviewing pinned
NetBSD 11 `sys/dev/usb/usbcdc.h`
(`654655e59c0a07a220db08a3e12954e2dd33b064`).
No real network activity, device requests, transfer, DMA or IRQ is added.
The separate CPU-only MAC string decoder accepts twelve hexadecimal
UTF-16LE digits and returns six descriptive octets. It does not retrieve
the string, assign an address, test uniqueness or bind an interface.

## Stage 23: CDC ECM endpoint-group metadata

A narrow standard ECM profile can now be classified from a complete
CPU-owned configuration snapshot. The helper shares the existing ACM
single-member Union decoder, checks the exact communication interface,
and relates it to an idle data alternate zero and the caller's explicit
nonzero data alternate. It describes one interrupt-IN notification
endpoint and one bulk-IN/bulk-OUT pair; endpoint descriptors remain raw
metadata without speed, scheduling or controller configuration decisions.
A conventional ECM communication/data-alternate fixture verifies the
advertised roles and distinguishes the idle alternate and unrelated ACM
function. Other layouts remain outside this narrow profile. It does not
select the alternate, bind a network interface, request any device
operation, generate packets, activate transfers, DMA or IRQ.

The independent CDC network notification decoder describes a connection
or a speed snapshot for the selected communication interface. The tagged
result keeps connection state distinct from advertised downstream and
upstream rates, including zero rates. Ordinary fixtures check connected,
disconnected, asymmetric 100/10 Mbit/s and symmetric 10/10 Mbit/s snapshots.
It does not change interface state, queue a notification or deliver packets.
The notification identifiers and header layout agree with the pinned
NetBSD 11 `usbcdc.h` reference above.

## Stage 24: passive SCSI READ CAPACITY(16) geometry metadata

The standard 32-byte SCSI READ CAPACITY(16) response describes a 64-bit
last logical block address, reported logical block size, physical block
size exponent, lowest aligned LBA and logical provisioning flags. The
pure decoder reads these CPU-owned bytes, derives block count and byte
size only when representable, and exposes the reported geometry without
changing the existing restrictive READ CAPACITY(10) storage path. Normal
fixtures include a 3 TiB 512e disk and a 16 GiB 4Kn medium. Wire layout
was checked against pinned NetBSD 11 `sys/dev/scsipi/scsipi_disk.h`
(`654655e59c0a07a220db08a3e12954e2dd33b064`).
The result is informational, not proof of support for large disks,
different sector sizes or provisioning operations. No command
serialization/submission, media access, DMA or IRQ is added.

## Stage 25: passive SCSI unit-serial VPD metadata

A separate metadata decoder accepts the complete standard SCSI VPD
unit-serial page (0x80), checks its advertised payload length and
supports up to 251 printable ASCII bytes. It retains the page's
peripheral qualifier/type, advertised length and normalized text
length, preserving internal spaces and trimming trailing padding
through the existing standard INQUIRY text helper. Empty text is
represented explicitly and no serial is logged or treated as a
unique identifier. Normal synthetic fixtures cover padded, unpadded,
empty and full-width text. The wire layout and reference field bound
follow pinned NetBSD 11 `sys/dev/scsipi/scsipi_all.h`
(`654655e59c0a07a220db08a3e12954e2dd33b064`).
No VPD request generation/submission, device discovery, storage access,
transport, DMA or IRQ is added.

## Stage 26: passive SCSI advertised VPD page metadata

The standard VPD supported-page list (0x00) advertises which Vital
Product Data pages a unit describes. The pure metadata decoder shares
the complete VPD header check with unit-serial metadata, requires the
standard ascending unique page-code list and retains the peripheral
qualifier/type, count and a fixed 256-bit membership map. A separate
read-only query checks whether a code appears in this CPU-owned
snapshot. Ordinary fixtures cover an advertised block-device list,
a minimal self-only list and distinction from the serial page.
Wire layout follows pinned NetBSD 11 `sys/dev/scsipi/scsipi_all.h`
(`654655e59c0a07a220db08a3e12954e2dd33b064`).
An advertised page is metadata only; it does not authorize or
generate a request, access media, bind a storage device, activate
transport, DMA or IRQ.

## Stage 27: normalized SCSI logical geometry metadata

The common capacity metadata helper now normalizes complete CPU-owned
READ CAPACITY(10) and READ CAPACITY(16) replies with an explicit format,
returning the same last logical block, block count, logical block size
and total bytes whenever representable. RC10's all-ones sentinel does
not supply a complete geometry. The more detailed RC16 decoder shares
the same calculation, avoiding duplicated 64-bit arithmetic. Ordinary
fixtures cover identical 4Kn logical geometry reported in both formats,
a conventional 512-byte logical geometry, and a 3 TiB RC16 report.
The established RC10 storage path and its 512-byte limit are not
changed: the normalized result is informational, not permission to
read, write, bind or register a medium. No command generation,
transport, DMA or IRQ is added.

## Stage 28: passive SCSI block limits VPD metadata

The block limits page (0xb0) for ordinary direct-access units reports
three common logical-block-count fields: preferred granularity, maximum
length and preferred length. The decoder shares the complete VPD page
check and interprets only this common prefix, including in longer page
layouts. A zero maximum is no reported limit, not permission to issue
an unrestricted transfer. Normal fixtures cover the original 12-byte
payload and an extended 60-byte payload. Other fields remain opaque.
The field layout follows the [T10 SBC-2 block limits proposal](https://www.t10.org/ftp/t10/document.03/03-028r2.pdf).
No I/O policy, disk access, command creation, transport or hardware
activation is changed.

## Stage 29: passive UVC VideoControl header metadata

For future webcam support the common configuration metadata layer now
interprets a complete standard UVC 1.0/1.1 VideoControl header for one
advertised video streaming interface. The returned fields are the BCD
class revision, advertised class descriptor length, clock frequency,
and streaming interface number. They are descriptive only: the caller
must already know the descriptor's class context, and no association,
format negotiation, camera control, image capture or streaming is
implemented. The byte layout is independently interpreted using the
[USB-IF UVC document set](https://www.usb.org/documents?search=Video+Class)
and [NetBSD 11's descriptor reference](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/usb/uvideoreg.h).
Normal fixtures cover UVC 1.0 and 1.1 at conventional clock rates. No
live requests, transport, DMA, IRQ or startup changes.

## Stage 30: passive UVC format and frame descriptions

The CPU-only VideoStreaming metadata helpers recognize conventional
YUY2 and NV12 uncompressed format GUIDs, plus the MJPEG format subtype.
They report declared format and default frame indices and frame counts.
For a corresponding uncompressed or MJPEG frame descriptor, the common
dimensions prefix supplies the advertised width, height and frame
index; the layout length is checked but timing and frame buffer size
information stays opaque. No dimensions are used to allocate memory,
select a mode, negotiate a stream, or interpret image bytes. Ordinary
fixtures cover YUY2 and NV12 VGA descriptions and QVGA MJPEG. The
layout reference is the same pinned NetBSD 11 descriptor header from
stage 29. This is not a webcam driver or runtime capture support.

A separate passive timing helper summarizes declared intervals in 100 ns
units: default, minimum, maximum, discrete count or advertised continuous
step. It does not choose a frame rate or activate a stream. Fixtures cover
ordinary one- and two-value lists and an advertised continuous interval
range for the supported YUY2, NV12 and MJPEG formats.

## Stage 31: passive USB Audio Class Type I format metadata

For future USB audio support the common descriptor layer interprets
complete UAC 1.0 Type I format descriptions supplied by an already
identified class context. Return the channel count, subframe width,
sample resolution, and advertised frequency range or discrete list
(up to eight entries). Frequencies retain their original order;
the minimum and maximum summarize the list. A continuous range is
not expanded into a list. The rate query checks membership in the advertised
list or inclusive continuous range, without selecting any runtime mode.
The nominal geometry query multiplies advertised channels by subframe bytes
and a supported nominal sample rate to describe bytes per audio frame and
bytes per second. It excludes transport framing and does not select a mode.
Non-advertised rates leave the output unchanged. The bounds query
summarizes nominal payload at the lowest and highest advertised
frequencies, without implying intermediate discrete frequencies are
supported or that a transport has sufficient capacity.
A Type I layout alone does not establish
the audio encoding or authorize any runtime mode. The wire layout
follows the [USB-IF Audio Data Formats 1.0 specification](https://www.usb.org/sites/default/files/frmts10.pdf).
Ordinary fixtures cover 44.1/48 kHz stereo, an 8–48 kHz mono range, and
a single 48 kHz mono rate and padded six-channel 24-bit samples with
an unordered discrete frequency list. No sample capture, playback, stream
configuration, device access, transport or hardware activation.

## Stage 32: passive UAC AudioStreaming General metadata

A separate complete UAC 1.0 AS General descriptor can identify the
advertised terminal link, processing delay in USB frames and audio
format tag. Recognize conventional PCM, PCM8 and IEEE_FLOAT Type I
tags in their explicit field instead of inferring the encoding from
the Type I format layout. No terminal graph is resolved and neither
sample handling nor a runtime mode is chosen. Ordinary descriptors
exercise all three tags and distinct terminal IDs, including zero delay.
The [USB-IF Audio Class 1.0](https://www.usb.org/sites/default/files/audio10.pdf)
and [Audio Data Formats 1.0](https://www.usb.org/sites/default/files/frmts10.pdf)
documents specify this layout and tag list. No audio sample access,
processing, streaming, transport or hardware activation.

## Passive UAC 1.0 Feature Unit control metadata

The AudioControl Feature Unit descriptor has separate advertised control
bitmaps for the master and each logical channel. The one-byte profile
reports mute and volume bits, source/unit IDs and the optional string
index, preserving other advertised bits. It does not resolve a terminal
graph, infer controls for absent channels, read mixer state or send
control requests. Wider control profiles remain unsupported. Synthetic
stereo and master-only descriptors exercise the documented layout.

## Offline USB audio descriptor report

The optional [developer-only USB audio report](../../../../releasetools/usb2-audio-report/README.md)
prints fixed illustrative UAC 1.0 profiles using the same metadata core.
It is built and checked with ordinary make, not installed or registered
as a MINIX service. The shared ELF32/ELF64 preflight also compiles and
relocatable-links the report against the same production metadata
object. No real device, file input or audio access is performed.

## Combined preflight for the complete CPU-only class metadata chain

The shared fixture entry point covers all eleven groups. It can also be run
with fail-fast undefined-behavior checks:

```sh
sh releasetools/test_usb2hcd.sh
USB2_UBSAN=1 sh releasetools/test_usb2hcd.sh
sh releasetools/test_usb2_i386_compile.sh
```

The full workflow runs the fail-fast UBSan fixture entry point and the i386
preflight before its release build.
It checks the service Makefile's actual C source manifest, then compiles
every source against real MINIX/NetBSD i386 headers under strict warnings
for UP and SMP, and combines the actual objects into one ELF32 relocatable
object. It checks declared public usb2_ functions against linked
definitions and rejects unresolved internal usb2_ references.
The class metadata subset (device, configuration, HID, storage, hub and
string descriptors, and CDC line coding/status) is independently linked from the same C sources for
both ELF32 and ELF64, comparing the public function symbol sets and
checking that no internal USB2 reference remains unresolved.
The default ELF64 check uses host headers; to test actual target headers
from an independently checked-out amd64 port, run:

```sh
USB2_AMD64_HEADER_ROOT=/path/to/amd64/checkout sh releasetools/test_usb2_i386_compile.sh
```

This optional check builds the portable class subset in both UP and SMP
configurations using the supplied target headers, without changing either
checkout. It does not claim structure ABI equivalence (CPU-native size
fields can differ), qualify the i386-specific hardware attachment for
amd64, or start a guest.
The storage metadata implementation also checks its fixed wire and
identity-field sizes against the shared ARM storage definitions at
compile time. None of these checks bypasses the future native executable
link or guest/runtime qualification. No startup or DMA/IRQ/device
activation policy changes.

For offline camera timing diagnostics, `usb2_uvc_interval_advertised` tests
one nonzero 100-ns interval against an already supplied frame descriptor.
A discrete list uses exact membership rather than its min/max envelope;
a continuous range uses its min-relative step (including a singleton).
This is an advertised timing observation only, not stream negotiation,
selection of a device mode, or evidence of measured frame rate.

### Declared external hub switching and overcurrent characteristics

The portable `usb2_hub_capabilities` helper interprets the USB 2.0 hub
descriptor's wHubCharacteristics: ganged, individual or no power
switching; global, individual or no overcurrent protection; compound
device and port indicator flags. This describes advertised static
characteristics only, not current port power, functioning protection,
or authorization to send a USB class request. Ordinary fixtures cover
all three modes and both bit encodings of the no-switching/no-protection
modes. This adds no hardware access or activation.

### Declared USB 2.0 configuration power

The portable `usb2_configuration_power` helper interprets a complete
current-speed configuration to report self-powered and remote-wakeup
flags plus declared maximum bus current in milliamperes. A self-powered
configuration may still declare nonzero bus current. The optional
[`usb2-power-report`](../../../../releasetools/usb2-power-report/README.md)
developer tool illustrates keyboard, hub, mass-storage and composite
profiles from synthetic descriptor streams only. Neither the core nor
the report assigns power budgets, chooses configurations, enables wakeup,
or measures electrical consumption.

The passive hub-status inventory aggregates supplied, decoded port observations.
It distinguishes unavailable observations from observed detached ports; counts
connection, enabled, powered, suspend/reset/overcurrent flags independently;
and counts speed only for connected, enabled ports. It does not poll ports,
activate hardware, infer attached-device totals, or set a power budget.

### Boot HID transport profile and button continuity (CPU-only)

`usb2_hid_boot_profile` describes a complete selected boot keyboard or
mouse interface and its HID descriptor at a caller-provided operating
speed. It accepts single-transaction interrupt endpoints with enough
capacity for the fixed 8-byte keyboard or 3-byte mouse report. The low/full
speed period is expressed in 125-us units from the advertised millisecond
interval; the high-speed period is decoded from its exponent. Low-speed
intervals below 10 ms, high bandwidth transactions, high-speed default
alternate packets over 64 bytes, and endpoints outside this bounded
profile are not accepted. The optional OUT endpoint has a separate
period and capacity. These are desired periods, not a periodic schedule.

The returned CPU-owned octets describe boot `SET_PROTOCOL` for the
selected interface, and keyboard-specific `SET_IDLE` (duration/report ID
zero) and `SET_REPORT` (one-byte standard LED output). The control
output description is available even when no interrupt OUT exists.
`usb2_hid_boot_led_report` accepts the five standard HID LED bits only;
it does not map MINIX input service LED identifiers. References: USB 2.0
sections 5.7.3/5.7.4 and HID 1.11 sections 7.2.2, 7.2.4, 7.2.6 and appendix F/G
([USB-IF HID specification](https://www.usb.org/sites/default/files/documents/hid1_11.pdf)).

`usb2_hid_boot_mouse_tracker_update` provides ordinary report-local
motion and descriptive changes of the three boot buttons after a known
baseline. A reset/disconnect or failed report discards continuity; the
next complete report is baseline-only and no lost transitions are
inferred. The existing keyboard state tracker retains its independent
baseline semantics. Both APIs preserve output on a failed report.

Use `USB2_UBSAN=1 sh releasetools/test_usb2hcd.sh` and
`sh releasetools/test_usb2_i386_compile.sh` for the actual host fixtures,
ELF32 UP/SMP driver and cross-data-model core object/link checks. The host
fixture covers the three speeds and all 255 nonzero interval values,
packet capacity, alternate and composite interface selection, control LED
fallback and all 64 mouse button-state pairs. Neither the new profile nor
fixtures send control requests, activate polling, assign devices, or
publish input events. A real selected configuration, protocol completion,
transfer ownership/cancellation, interrupt scheduling, input service
mapping and physical Eee testing remain separate work.

### CPU-only periodic polling plan for a boot HID input endpoint

The new planner accepts an already validated boot HID profile. Direct
low/full-speed UHCI uses whole-frame power-of-two spacing no longer
than the requested cadence; the chosen phase must be frame-aligned.
High-speed EHCI uses exact exponent-derived spacing, a nonzero start
mask and the corresponding frame stride/phase for a 1024-entry periodic
list. Longer periods are explicitly unsupported by this fixed list
model. It does not infer a split transaction path for low/full-speed
devices behind an EHCI hub.

The planner rechecks report length, endpoint direction, interface
protocol and requested period; rejected input leaves the output intact.
The 60,036 valid input interval/phase combinations and refusal cases
exercise the same production metadata implementation with sh/Bash,
normal and UBSan host runs; the existing actual ELF32 UP/SMP driver
object links and portable ELF32/ELF64 class-link comparison pass.
USB 2.0 interrupt timing and EHCI 1.0 section 4.10.7 provide the cadence
and microframe conventions ([Intel EHCI specification](https://www.intel.com/content/dam/www/public/us/en/documents/technical-specifications/ehci-specification-for-usb.pdf)).
This is planning data only: no QH/TD pointer, bus-master activation,
hardware scheduling, class request or input injection is performed.

The boot HID periodic plan can now be expanded into a CPU-owned full
1024-frame membership map. For direct UHCI, a nonzero entry means the
endpoint is due in that frame. For direct EHCI, a nonzero entry is its
microframe start-mask. An invalid profile or phase leaves the output
untouched. This table is not an EHCI/UHCI frame-list or DMA descriptor,
does not combine endpoints or reserve bus bandwidth, and does not
activate physical polling. Host tests use absolute microframe arithmetic
to compare every entry at representative first/last phases.
