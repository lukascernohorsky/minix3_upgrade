# Physical acceptance: ASUS Eee PC 1000H

**English** | [Čeština](EEE1000H-QA.cs.md)

Status: **NOT RUN on physical hardware**. Reference is the stable i386
[CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036)
(19/19), commit `d09b02788905222dfb03b734664ea35222aa2b03`.
Use the [BIOS USB artifact](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036/artifacts/17916701133),
not the x64 UEFI image. It passed the emulated Atom N270/2 GiB profile;
this does not qualify actual hardware. Download before its GitHub expiry
or use a newer verified stable artifact.

## A. Boot only (no installation)

1. Record test date, CI run/commit, BIOS version, installed RAM (2 GiB),
   controller mode and available disk capacity. Keep firmware and SATA
   settings unchanged; do not flash firmware. If a working OS exists,
   obtain local inventory using `lspci -nn`, `lsusb` (Linux) or
   `pciconf -lv`, `usbconfig list` (FreeBSD 15.2-RELEASE or later);
   remove serial numbers and MAC addresses before sharing.
2. Extract `minix_x86_usb_bios.img.gz` and compare the raw image SHA-256
   with the matching line in `SHA256SUMS.raw`. Use a disposable empty
   USB device, independently identify it by model and capacity, write
   the raw image to that whole USB using a trusted image writer and
   verify the write. This erases the selected USB. Disconnect other
   disks if practical.
3. On the Eee, choose Legacy BIOS USB. Do not select x64 UEFI. Match the
   installer menu to actual controller mode (the IDE-compatible profile
   was qualified in QEMU; physical AHCI is not yet qualified).
4. Confirm display, built-in keyboard, login as root and the commands:

   ```sh
   id -u
   uname -a
   sysctl -n hw.ncpuonline
   mount
   ```

   Expect UID 0, MINIX i386; record actual CPUs (1 or 2), RAM-root mounts
   and device observations. Do not run `setup` or change partitions.
   On failure photograph the last visible message and record the stage.

## B. Separately authorized installation on an empty SATA SSD

Proceed only after A passes and the operator explicitly confirms a
dedicated empty SSD may be erased. No existing data or other attached
disks. Inspect the installer disk list and actual capacity; do not assume
a fixed device number. Stop if anything is ambiguous.

The development `at_wini` ATA/IDE compatibility driver now keeps full
48-bit LBA addresses and explicitly accepts fixed 512-byte logical sectors
(including 512e); native 4Kn media are rejected rather than accessed with
wrong sector geometry. These offline tests do not establish AHCI, physical
SSD, partition-table, filesystem or installation support above 2 TiB.
Use the actual controller mode and capacity checks for hardware acceptance.

Boot the verified BIOS USB and run the native `setup` menu; do not use
UEFI-only options `-E`, `-G`, `-U`. Follow the
[installation guide](INSTALL.md). Record the selected disk/partition and
all warnings. Use normal documented shutdown before removing USB.

## C. Independent installed boot and persistence

Remove the USB while powered off. Boot from SSD alone. Repeat the commands
in A; use `mount` to confirm root, /usr and /home reside on the intended
SSD, not the USB or RAM-root. Only on the newly installed dedicated disk,
create a new unique QA directory (stop if it already exists):

```sh
mkdir /home/minix-qa-117 &&
printf '%s\n' 'MINIX Eee QA #117' > /home/minix-qa-117/marker &&
cat /home/minix-qa-117/marker &&
cksum /home/minix-qa-117/marker &&
sync
```

Stop if any command fails. Record the checksum before running a separate `shutdown -r now`. After SSD-only reboot, repeat `cat` and `cksum` and compare. Never run
reinstall or reformat by default.

## D. Source preservation and evidence

Compare original raw image file SHA-256 before/after. If using readback
from the actual USB, compare only its original image-length prefix to
the raw image; do not hash a larger device as though it were the same file.
Mark missing readback NOT RUN. The historical UEFI reinstall tests do
not establish physical BIOS reinstall behavior.

| Stage | Result (PASS / FAIL / NOT RUN) | Evidence |
| --- | --- | --- |
| Artifact checksum and USB write | NOT RUN | |
| BIOS boot, display and keyboard | NOT RUN | |
| Root login, i386, RAM-root mounts | NOT RUN | |
| Separately authorized empty SSD installation | NOT RUN | |
| SSD-only boot and intended mounts | NOT RUN | |
| Marker and checksum after reboot | NOT RUN | |
| Source USB readback/preservation | NOT RUN | |

Subsequent device qualification (USB HID, Ethernet, audio, touchpad)
requires separate approved physical tests; local inventory does not imply
functional support.

The active standard PS/2 keyboard/mouse service now separates i8042 byte
classification from relative three-byte packet decoding. It preserves
signed ninth-bit motion down to -256, suppresses an overflowed axis while
retaining the other axis and button changes, and does not swallow an AUX
motion byte 0xfa as a keyboard LED acknowledgement. Timeout/parity and
failed reads discard affected partial frames; failed LED writes retain the
queued command for a later poll. Raw relative axis orientation is unchanged.

Run the CPU-only and mock-interrupt regression plus real i386 UP/SMP
service-object checks with `sh releasetools/test_pckbd_ps2.sh`; set
`PCKBD_UBSAN=1` for the host undefined-behavior check. This proves neither
the Eee's physical PS/2 interface nor Elantech absolute or multitouch
operation. During separate physical testing record sustained motion,
left/right clicks and keyboard LEDs while moving the touchpad, with
no unexpected cursor jumps or stuck buttons.

The active ACPI PCI interrupt-route reader now validates the complete
ACPICA-provided `_PRT` buffer before any link-resource lookup, checks full
64-bit addresses before selecting the PCI device, and publishes a named
`_CRS` route only after the resource walk succeeds. Conflicting or unresolved
function-specific routes for the same device/pin are unavailable under the
current function-independent MINIX IPC ABI; the existing PCI swizzle and
firmware-line fallbacks remain unchanged. PIC mode or a missing PCI root
does not invent IRQ 0. See the [driver routing notes](../../minix/drivers/power/acpi/PCI-ROUTING.md).
Run `sh releasetools/test_acpi_pci_prt.sh` (optionally with
`ACPI_PRT_SANITIZE=1`) for host fixtures and real i386 object qualification.
These tests do not establish the Eee's physical ACPI table, IRQ wiring,
Ethernet or SATA operation.

The isolated Atheros L1E `ale_probe` now verifies actually disabled
TX/RX queues, completion mailboxes, MAC and interrupt mask before and after
the bounded idle wait. It rejects dropped disable writes, inaccessible
registers or reappearing enable bits and verifies PCI command-register
restoration. Run `ALE_UBSAN=1 ALE_TARGET_COMPILE=1 sh releasetools/test_ale_probe.sh`
for fake-register and real i386 UP/SMP object checks. The probe remains
opt-in and non-networking: no DMA ownership, packet transfer, wired Ethernet
interface or physical AR81xx qualification is implied. Confirm the exact
physical PCI ID before following the [probe notes](../../minix/drivers/net/ale_probe/README.md).
The TX core now also stages the real NetBSD-reference 16-byte descriptors,
uses a three-entry hardware reserve, and separates staged reservations
from independently acknowledged publication. Completion validation retires
only whole published packet metadata. The host test includes all 41,760
consumer-index combinations across 32-, 256- and 1020-entry rings; this still
does not execute the hardware TX path or establish DMA ownership.
The RX core now decodes actual RRS status and global sequence from
CPU-owned snapshots, including 3,046 length/producer combinations, flagged
runt drops, incomplete/stale sample refusal and two-page maximum-tail
progression. It requires independently confirmed publication and inactive
page ownership before recycle, and keeps tickets monotonic across verified
reset. This is not hardware RX or buffer ownership qualification.
The staged DMA planner validates all six page-aligned mapped regions,
shared high-address window (native i386 strictly 32-bit), disjoint extents,
independently qualified lease/reset generation and pristine TX/RX metadata.
Its exact 12-register sequence is an inert plan: no real page-valid write,
DMA load, bus mastering, queue/MAC enable or IRQ. All 248 legal TX ring
sizes and mock-register sequence pass the host fixture; physical DMA and
network qualification remain pending.
The dormant preparation layer limits its abstract operations to nine
32-bit layout-only writes, validates the same quiescent ownership epoch,
requires immediate and whole-prefix readback, and retains a reverse
rollback journal even for callbacks that fail after attempting a write.
It refuses all deferred activation writes and stops on competing writers.
The 99 per-register fault cases use only a mock bus; the MINIX probe has no
hardware callback binding to this layer.

Optional offline checksum tool: `sh releasetools/verify_minix_artifact.sh /path/to/minix_x86_usb_bios.img /path/to/SHA256SUMS.raw`. It accepts regular raw files, never a device.

The offline USB2 hub-status inventory distinguishes unavailable observations
from observed detached ports. It is not a live USB enumeration or proof of
working Eee PC USB storage.

For a previously captured regular-file readback, verify the image-length
prefix without hashing unused device capacity:

```sh
sh releasetools/verify_minix_usb_readback.sh minix_x86_usb_bios.img SHA256SUMS.raw readback.raw
```

This first checks the original artifact, then compares every original
byte against the captured prefix. Short or differing captures, an alias
of the source file, and reader failures are rejected. Extra trailing data
is ignored. The command does not open the actual USB device and cannot
establish where the captured file came from. Record PASS for preservation
only when the operator independently confirms the readback provenance.

### Offline preflight and operator record

Use `sh releasetools/eee1000h-offline-qa.sh artifact minix_x86_usb_bios.img SHA256SUMS.raw`
to check the extracted BIOS artifact without opening a USB or SSD device.
It checks the SHA-256 manifest and the expected legacy BIOS MBR: nonempty
boot code, boot signature, exactly one active MINIX partition (type 0x81,
start sector 32) and partition length matching the file size. A matching
checksum alone cannot establish that the file has this layout. Neither
check proves MFS contents, bootability or physical compatibility. Use
`sh releasetools/eee1000h-offline-qa.sh preflight --amd64-tree ../minix-amd64-port`
for CPU-only source fixtures. The following command records manually observed
outcomes; start with all NOT_RUN and record PASS only after each actual step:

```sh
sh releasetools/eee1000h-offline-qa.sh record NOT_RUN NOT_RUN NOT_RUN NOT_RUN NOT_RUN NOT_RUN NOT_RUN
```

Fields, in order: artifact/write, BIOS boot, root login, installation, SSD boot,
marker preservation, USB source preservation. Exit 0 requires all recorded PASS;
1 denotes a recorded failure, 2 invalid/inconsistent input, 3 incomplete.
No physical hardware verdict is generated by this software.

| Expected reference (confirm exact device) | Observed vendor/product or UNKNOWN | Date/evidence | Physical functional status |
|---|---|---|---|
| Intel Atom N270, 2 GiB RAM | UNKNOWN | — | NOT_RUN |
| Intel 945/GMA950 VGA | UNKNOWN | — | NOT_RUN |
| ICH7-M SATA | UNKNOWN | — | NOT_RUN |
| EHCI/UHCI USB2 | UNKNOWN | — | NOT_RUN |
| Atheros wired Ethernet | UNKNOWN | — | NOT_RUN |
| Ralink wireless | UNKNOWN | — | NOT_RUN |
| Intel HDA / Realtek ALC | UNKNOWN | — | NOT_RUN |
| Elantech PS/2 touchpad | UNKNOWN | — | NOT_RUN |
| ACPI battery/lid/thermal | UNKNOWN | — | NOT_RUN |

An inventory match does not establish a working driver. Record neither
serial numbers nor MAC addresses in shared test records.

### Offline report exit-status regression

The Ralink, Elantech, ACPI battery/platform, HDA and USB2 audio report
checkers must accept only a successful command with the expected output.
A shell comparison or output filter alone can accidentally accept correct
text printed by a failing command. Each checker now captures and verifies
the exit status before comparing or filtering text; the previous expected
values and invalid-argument tests stay intact. The HDA success marker is
printed only after its final amplifier cases.

The existing offline driver diagnostic lane runs
`releasetools/test_report_success_status.sh` against the real compiled
reports in both normal and UBSan configurations. Its disposable wrapper
returns status 73 after successful real output; the checker must propagate
that exact status and the wrapper must record that injection occurred.
Later filtered HDA/ACPI and USB2 audio profile calls are checked separately.
All six previous checkers accepted the injected failure in local negative
controls. All six corrected real reports and nine failure injections
passed in each configuration (30 local cases). This does not read hardware
or establish physical Eee PC compatibility.

The dormant ALE backing-lifetime fixture checks all six page-rounded regions,
zero/pre-sync callback order, reverse failure cleanup, and irrevocable
retention upon address export to the actual planner. The existing VM-only
DMA lease is limited to one 64 KiB allocation per BDF with no driver IPC,
whereas each RX backing region requires 200704 rounded bytes. Ordinary
`alloc_contig`/`free_contig` cannot certify retention across owner death or
DMA drain. No live allocator/activation, network traffic or physical test
is claimed by the new fixture.

The legacy USB mass-storage service additionally qualifies ordinary SCSI
READ/WRITE(10) ending-LBA bounds, unsigned high-bit capacity decoding and
BOT status/actual transfer accounting. Incomplete fixed-size responses
cannot report success; allocation-length replies retain valid padded
prefix/residue semantics. The existing transport still rejects short actual
URBs. Host/UBSan and full i386 service object checks do not qualify physical
USB boot or native USB controller support.

Legacy USB storage enumeration shares the actual USB2 descriptor/BOT
metadata core: exact single-interface claim, default alternate, complete
configuration, valid bulk endpoints and packet sizes, and atomic publication.
The existing 128-byte request limit remains; truncated configurations and
failed requests leave both endpoints invalid. The mock control transfer and
strict i386 source build are not a physical USB boot or controller test.

Legacy USB storage now exposes only the actually encoded LUN0 minor range,
retains immutable READ CAPACITY separately from mutable partition geometry,
checks bounds on every transfer/open, and reports conventional bounded CHS.
On disconnect, stale partition/capacity state is invalidated and old open
counts must close before a new medium can be admitted. Successful mocked
URB completions are checked against the attachment epoch. This does not
establish DDEKit outstanding-transfer cancellation or physical hotplug;
all regression I/O is in-memory and no real disk was accessed.
