# Physical acceptance: ASUS Eee PC 1000H

**English** | [Čeština](EEE1000H-QA.cs.md)

Status: **NOT RUN on physical hardware**. Reference is the stable i386
[CI #123](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52111467747)
(19/19), commit `3375d2bb66db34dcae26431893939b9b385214eb`.
Use the [BIOS USB artifact](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52111467747/artifacts/17978279830),
not the x64 UEFI image. It passed the emulated Atom N270/2 GiB profile;
this does not qualify actual hardware. Download before its GitHub expiry
or use a newer verified stable artifact. The BIOS USB ZIP has SHA-256
`b3a513cbcdc7a2d7ff4d128e6a8f5f93dc0a178ad32a212118dd02f4c3c9c41a`
(GitHub archive digest, not the raw disk digest) and expires 2027-03-27.
For another run, replace the CI number, commit, artifact identity, checksums
and marker label throughout the operator record. Do not mix runs.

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
mkdir /home/minix-qa-123 &&
printf '%s\n' 'MINIX Eee QA #123' > /home/minix-qa-123/marker &&
cat /home/minix-qa-123/marker &&
cksum /home/minix-qa-123/marker &&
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
The LED watchdog now starts with pending work, retries only unsent bytes
on a quiet controller and monitors the last ACK even with an empty queue.
Rapid LED changes replace only the newest unsent mask; transmitted bytes
retain their exact value through acknowledgement or explicit RESEND.
Initialization stops on controller read/write failure, busy timeout or
missing/invalid reply rather than proceeding with an unknown value.
A stalled sent byte remains pending; automatic hardware reset is not
implemented. The translated set-1 Pause key now generates a press and
release only after the complete six-byte sequence, not after a partial
prefix. A mismatched or invalid byte abandons the incomplete prefix; an
ordinary following key or a new extended prefix is decoded normally.
Repeated E0 prefixes retain extended-key decoding, with the existing
Print Screen synthetic-shift suppression and Ctrl-Break mapping intact.
Mouse packets and LED ACKs still use their independent paths.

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

The staged ALE L1E candidate includes inactive TX/RX descriptor and
completion bookkeeping, DMA layout and backing ownership via host callback
fixtures. Run `ALE_UBSAN=1 ALE_TARGET_COMPILE=1 sh releasetools/test_ale_probe.sh`
for functional fixtures and actual ELF32 UP/SMP driver object/partial-link
checks. These do not activate DMA or establish packet transfer, physical
device ownership, or Eee PC hardware qualification.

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

### Separate runtime USB/HID observations (optional)

A BIOS USB loader or working built-in PS/2 keyboard does not prove a
native USB/HID service. After reaching the normal MINIX login, and only
during a separately approved device test, use an ordinary wired USB
keyboard and mouse, leaving the built-in keyboard available. Record
independent results for:

| Observation | Result | Evidence |
| --- | --- | --- |
| External keyboard typing letters, digits and Backspace (no command execution) | NOT RUN | |
| External keyboard Shift and Caps Lock behavior | NOT RUN | |
| Mouse motion and buttons, where a native mouse interface is available | NOT RUN | |
| Same keyboard works after an ordinary unplug/replug | NOT RUN | |
| Built-in keyboard still responds | NOT RUN | |

A keyboard responding only inside BIOS is not a runtime pass. If any
runtime interface is absent or unqualified, record NOT RUN or FAIL as
appropriate; do not activate experimental services simply to obtain a
green result. These device observations do not change the seven-stage
installation record. USB storage hotplug is not part of this test.

The separate operator record uses the order root login, USB typing,
modifiers, mouse, replug, built-in keyboard:

```sh
sh releasetools/eee1000h-offline-qa.sh record-hid NOT_RUN NOT_RUN NOT_RUN NOT_RUN NOT_RUN NOT_RUN
```

Replace only observations actually made with PASS or FAIL. Exit status:
0 = all recorded stages passed, 1 = recorded failure, 2 = invalid or
inconsistent evidence, 3 = incomplete. PASS for modifiers or replug
requires working USB keyboard typing. This is only an evidence record,
not a hardware test or installation acceptance.

### USB2 boot HID transport prerequisites (offline)

The shared USB2 boot HID core now describes bounded interrupt endpoints
at their observed low/full/high speed, preserving separate IN/optional
OUT cadence and report capacity. It prepares CPU-only descriptions of
boot protocol selection and standard keyboard idle/LED control reports;
mouse button continuity is recorded only between complete reports with
a known baseline. The first valid report after a gap is baseline-only.
Run `USB2_UBSAN=1 sh releasetools/test_usb2hcd.sh` and
`sh releasetools/test_usb2_i386_compile.sh` for the host and ELF32 checks.
The profile sends no requests, starts no polling, and delivers no native
input events. Physical USB typing, modifiers, mouse and replug remain
NOT RUN. See the [USB2 driver notes](../../minix/drivers/usb/usb2hcd/README.md).

### VirtIO block virtual storage prerequisite (offline)

For the separate virtual-machine storage path, run
`sh releasetools/test_virtio_blk_transfer.sh` (optionally with
`VIRTIO_BLK_UBSAN=1`). The actual virtio-blk driver transfer and flush
entry points are exercised against a private in-memory disk: two-sector
write/read, a read clipped at a partition boundary, exact final-sector
access, EOF/empty request and standalone cache flush. The fixture
substitutes mapping and queue completion; the production driver and
freestanding fixture also compile/link as ELF32 in UP and SMP modes.
On a Linux host capable of executing ELF32, set
`VIRTIO_BLK_RUN_ELF32=1` (and optionally `VIRTIO_BLK_RUNNER=qemu-i386`)
to run the genuine 32-bit fixture with target headers.

This is not a QEMU device, a MINIX boot, a real SATA SSD test, or evidence
of persistent cache flush. Later virtual disk qualification must boot
MINIX, perform a normal file write/read, sync, and verify the same file
after restarting from the installed virtual disk.

### Exact USB-to-SATA installed ESP evidence

The unified `auto`/display USB installer builds a separate installed ESP
that contains the normal storage-root modules and matches its console
profile. The serial USB profile instead copies the installed ESP from
the release ISO. Setup writes the exact embedded payload and verifies
every byte; the EFI filesystem is not intentionally changed by setup.
A separate ISO-mastered image is therefore not the oracle for an
auto/display USB installation.

CI transports the exact USB RAM-root member
`minix_x86_usb_installed_esp.img` together with the USB image in the
checksummed boot fixture. The clean-install and restored-disk checks
both use that sidecar and still require identical complete 64 MiB bytes,
FAT metadata, MBR/subpartition layout and root/home/usr MFS metadata.
Use `sh releasetools/verify_minix_installed_sata.sh SATA.img USB-ESP.img`
for a matching USB build; `--iso` is only for the matching ISO payload.

The i8042 initialization now checks the actual second-port clock bit
rather than the first-port disable bit. After the controller self-test,
it restores configuration with interrupts off and probes the optional
AUX clock transition, interface test and source-specific mouse replies
before installing its IRQ. If the AUX interface or mouse is unavailable,
the normal keyboard initialization and initial LED handshake continue.
Runtime keyboard ACK and relative mouse packet routing are unchanged.
The host fixture covers a single channel, working dual channel with
actual button/movement routing, stuck clock, failed interface test,
missing reply, non-ACK and wrong-source ACK, plus existing keyboard and
mouse regression cases. Both UP/SMP production objects partially link as
ELF32. This is not a physical Eee PC result; check the real internal
keyboard and pointing device after boot.

### PS/2 keyboard LED retransmission

The keyboard driver now retains the exact transmitted command or LED
mask byte while it awaits acknowledgement. Only a valid keyboard-port
RESEND reply authorizes retransmission; a mouse motion byte, corrupted
reply or silent timeout cannot do so. Each byte can be retransmitted at
most three times. If that limit is exhausted, LED output is disabled
until driver reinitialization rather than sending new commands into an
unknown keyboard state. Ordinary keyboard and mouse events still route.

The actual driver host fixture checks command and final-payload resend,
a newer queued LED request overwriting the old buffer, loss of a write,
source separation, invalid replies and exhaustion with subsequent key
events. The existing exhaustive classification, keyboard/mouse packet
and controller initialization cases remain. Run
`PCKBD_UBSAN=1 sh releasetools/test_pckbd_ps2.sh`; both UP and SMP
production ELF32 objects and partial links are checked. On the physical
Eee PC, still verify Caps Lock/Num Lock changes and real typed keys;
no physical input qualification is claimed here.

### Coalesced PS/2 input and deferred draining

The shared controller IRQ entry drains up to 32 bytes from either input
source. A consumed ACK, an explicit resend response or a corrupt
consumed byte no longer terminates the whole drain. A controller I/O
failure stops the current drain and schedules one retry for the next
tick. A failure during that retry without consuming a byte stops rather
than polling indefinitely. At the budget boundary, the same one-tick
timer continues draining; it stops at an empty controller and does not
duplicate an already scheduled continuation if another IRQ arrives.
Pending keyboard LED writes are attempted only after the drain observes
an empty controller, with the original ACK and retry rules intact.

The real driver host fixture exercises coalesced keyboard, mouse, ACK and
corrupted input in one notification, more than two full budgets with no
new IRQ, the exactly-full boundary, overlapping IRQ/timer and controller
read failure with deferred recovery, persistent errors, and a distinct
error after progress. Both UP/SMP production ELF32 links and
normal/UBSan model tests pass. Real hardware IRQ delivery and timing
remain to be checked on the Eee PC; this is not physical validation.

### USB2 boot HID periodic poll planning (offline)

The checked boot-HID input profile now produces direct UHCI frame
stride/phase or EHCI high-speed frame stride/phase and microframe mask.
Periods beyond one 1024-frame EHCI list are explicitly unsupported;
low/full-speed split scheduling through an EHCI hub is not implied.
The real portable core passes 60,036 interval/phase cases, invalid
inputs, and ELF32 UP/SMP plus the cross-data-model object link.
This does not activate USB polling or deliver device input; DMA lifetime,
hardware schedule setup and native guest/physical testing remain pending.

The HID planning regression also expands the complete 1024-frame CPU
membership map, comparing it with absolute microframe timing. This is
not a controller DMA frame-list, bandwidth reservation or physical HID
polling. The hardware acceptance results remain NOT RUN.

The LED regression now reproduces a long burst of ordinary Caps Lock and
Num Lock changes while either the command or its mask is awaiting ACK.
Only the latest unsent desired state remains pending; the in-flight mask
is preserved verbatim on RESEND. A busy controller similarly retains
one complete newest transaction. The old queue dropped the latest state
when full, leaving the LEDs stale. Actual IRQ fixtures and strict i386
UP/SMP object compilation passed; physical LEDs still require testing.
