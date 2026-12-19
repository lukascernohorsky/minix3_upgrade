# Native MINIX x64 UEFI development profile

The imported NetBSD EFI sources and MINIX BIOS libi386 are from incompatible
generations. The dedicated MINIX build profile uses the native NetBSD
`bootx64/multiboot64.S` trampoline and GNU-EFI's firmware filesystem services,
not GRUB or QEMU direct kernel loading. It loads the real ELF32 kernel at its
physical PT_LOAD addresses, loads the 12 release modules in ABI order, builds
a 32-bit Multiboot1 information structure from the EFI memory map, exits boot
services, and transfers control using the existing native NetBSD trampoline.

This first profile intentionally uses the serial console and fixed release
paths on the ESP; it does not yet implement the general NetBSD boot.cfg menu
or GOP console. The unmodified BIOS HDD/ISO tests remain mandatory. A separate
64 MiB ESP HDD is built and its OVMF boot must reach a root login and pass the
same shell checks. No direct boot fallback can satisfy this test.

Build the x64 EFI application on a host with GNU-EFI:
`sh releasetools/build_minix_efi.sh /tmp/bootx64.efi`.
For a release image supply `EFI_SIZE=67108864 EFI_BOOTX64=/tmp/bootx64.efi`
to the existing x86 HDD image script.

UEFI status is experimental until the OVMF gate passes. Physical hardware,
GOP/keyboard console, IA32 UEFI and Secure Boot are not validated by this
profile. Secure Boot must be disabled.

The QEMU gate passed in [CI #54](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/49887658387)
for both BIOS and UEFI HDD/ISO. That result does not cover physical hardware.

## M08a: native UEFI installation medium (experimental)

The `cd` build profile uses `bootcd=1 cdproberoot=1` rather than a fixed HDD
root. `build_minix_uefi_iso.sh` creates a separate UEFI-only El Torito ISO
from the existing installation ISO using the real release kernel and modules.
The original BIOS ISO and HDD profile remain unchanged. CI must boot the
new ISO with OVMF, no HDD and fresh firmware variables, authenticate root,
verify the installation set and locate `setup`. This gate does not install a system.

## M08b: installing to a fresh target disk

The UEFI ISO carries a separate 64 MiB FAT32 installer payload at
`/usr/i386/binary/uefi-esp.img`, also accessible through the original
`/i386` symlink. Mapping below that symlink during ISO mastering would
replace it with a directory and hide the release sets from `setup`. The
builder verifies that the symlink survives and that the embedded image is
identical to the staged image. The payload uses the native **installed**
loader profile, whose root is `c0d0p0s0`. The prebuilt HDD image still uses
`c0d0p0`, and the El Torito loader still probes for the CD.

Boot the UEFI ISO, log in as root on the serial console, and run
`setup -E /dev/c0d0`. This is a **fresh-disk-only** installation. Use a
dedicated empty first IDE disk, not a disk with data to keep. Setup only
accepts that device and requires typing its full name to confirm. It
refuses a mounted target or any nonzero data in the first or last 64 KiB
where supported partition tables are detected. This is not a scan of all
disk contents. Setup creates a MiB-aligned MINIX primary partition and a
64 MiB MBR EFI System Partition (type `0xef`). It creates the usual
root, /usr and optional /home subpartitions, then writes and reads back
the FAT32 EFI payload after unmounting the installed filesystems. It never
reuses an existing ESP. After setup finishes, shut down, remove the ISO,
and boot the target disk.

CI installs onto an empty disposable 4 GiB QEMU disk. It then verifies
the MBR and ESP and boots that disk in a separate OVMF process using
fresh firmware variables, without the ISO. It checks the mounted root,
/usr and /home and runs the normal root and userland regression checks.
The ordinary BIOS `setup` flow and prebuilt UEFI HDD remain separate
gates. Existing-disk installation, GPT, EFI upgrades and physical hardware
remain outside this profile.


## Native UEFI ACPI handoff

The MINIX x64 EFI profile discovers the ACPI 2.x RSDP via the firmware
configuration table, falling back to the ACPI 1.0 GUID. Both checksums
are validated for an extended RSDP. A copy remains in ACPI-reclaim memory
below the i386 kernel mapping and is passed as `acpirsdp` via the existing
Multiboot1 command line; ACPI table memory remains excluded from the RAM
allocator. BIOS loaders continue using the EBDA and BIOS ROM scan.

The early kernel accepts validated XSDT or RSDT entries and checks table
lengths and checksums. Unrepresentable addresses are rejected rather than
truncated. The legacy poweroff path accepts only bounded constant S5
packages; general AML and hardware-reduced ACPI are not implemented by
this early parser. The userspace ACPI service receives the physical RSDP
address through the existing machine information ABI.

Host fixtures: `sh releasetools/test_efi_acpi.sh`. With
`MINIX_REQUIRE_UEFI_ACPI=1`, the native OVMF boot harness requires
`ACPI: UEFI RSDP, XSDT, ... valid tables` (or RSDT) before login.
Physical firmware, full power-management support, and tables entirely
above the 32-bit addressable range still require validation or further
development.


## Updating an existing native UEFI installation

Boot the new installation medium and use `setup -U /dev/c0dN` (currently
N=0..7 within controller 0, as supported by the driver). The installer accepts the native MBR layout produced by
`setup -E` and the four-role GPT profile produced by `setup -G`, verifies
that the target is unmounted and requires explicit confirmation. Choose R to retain /home (root and /usr are reformatted) or
F to erase the old installation, including /home. The original 64 MiB
ESP is backed up before formatting; failure to make the backup aborts.

After installing and verifying the new files, the installer writes and
verifies the matching ESP image, preserving the disk identity and primary
partitions. A copy of the previous ESP remains in
`/usr/adm/minix-efi-previous.img`. On write/readback failure it attempts
to restore the old ESP and reports failure, not success. This is not a
transactional OS rollback: old boot modules may not match the new root,
and sudden power loss still requires rescue media.

Host fixtures: `sh releasetools/test_efi_upgrade.sh`. With disposable
QEMU targets, `test_minix_uefi.py --reinstall` verifies retained home;
`--reinstall --full-reinstall` verifies erased home; and
`--reinstall --upgrade-from OLD.img NEW.img ...` exercises distinct
releases. The last case requires an ESP payload that actually differs.


## Disk relocation beyond the first two slots

The installed EFI path uses its MBR signature, not the SATA port number.
Controller 0 may expose up to eight AHCI minors (four for the IDE driver).
The early root resolver checks each minor, refuses duplicate signatures,
and updates only installer-managed root, /usr and /home entries when the
resolved disk changes. The QEMU harness can relocate an AHCI installation
to port 3 and checks that root and /home follow it. Additional controllers,
USB-storage and NVMe namespaces require explicit driver enumeration support.

## Clock initialization

The CMOS RTC is still the primary clock source. The EFI loader also
calls GetTime before ExitBootServices and passes a validated calendar
value to startup. If CMOS initialization fails, startup tries that
value before the fixed emergency date. Explicit UTC is honored;
unspecified firmware timezone is interpreted using the guest timezone.
Specified firmware timezone offsets (-1440..1440 minutes) are normalized
to UTC in the loader, including previous/next day, month, year and leap
day transitions. Daylight adjustment is already included in the offset.
The host fixtures validate offsets, leap days, field bounds and command quoting;
MINIX_REQUIRE_RTC=1 verifies live guest time against host time at login
and rejects the fixed emergency date in QEMU.

## Opt-in runtime matrix

Use existing disposable installed and prebuilt HDD images. The matrix
always snapshots inputs, creates fresh OVMF variables for each case,
continues after failures and records PASS/FAIL independently:

    python3 releasetools/qa_minix_runtime.py installed.img prebuilt.img \
        OVMF_CODE.fd OVMF_VARS.fd results

Optional flags: --smp checks 2/4/8 online CPUs (requires an SMP kernel);
--virtio checks transitional VirtIO block on the prebuilt image and a
restricted user-network NIC on the installed image; --acpi-service checks
the userspace ACPI service with images built using
MINIX_EFI_ACPI_SERVICE=1. The default matrix tests actual ACPI shutdown
via QMP, static C and C++ compilation, parallel VM regressions, process
isolation and RS refresh of the random driver. These are acceptance
tests, not claims that currently untested configurations already work.

FreeBSD: run the prebuilt image on a disposable copy with
`sh releasetools/boot_minix_bhyve.sh prebuilt.img /path/to/BHYVE_UEFI.fd 2`
as root, with vmm loaded. This manual test does not write the source
image or require access to any real disk.

## GPT stage 1: read-only identity audit

`cdprobe -G disk sector_count raw_esp_guid` reads a protective MBR, both
GPT headers and both partition entry arrays. It requires valid CRCs,
consistent primary and backup copies, in-range and nonoverlapping entries,
and a unique EFI System Partition GUID. GUID input is 32 lowercase hex
characters in raw EFI device-path byte order (not canonical UUID text).
The output is the ESP start LBA and number of sectors. Presently the
audit is limited to 512-byte logical sectors and bounded table sizes;
hybrid MBR and damaged copies are deliberately refused. It never writes.

This is an initial GPT primitive, not GPT installation or boot support.
Integration still needs an assigned MINIX root partition type, driver
partition/minor mapping, passing the ESP GUID through the loader to the
root resolver, installer alignment/partition creation, and duplicate
identity checks across all disks. Existing MBR boot is unchanged.


### Native USB mass-storage root (M08, partial)
The USB storage service now calculates READ CAPACITY(10) with a 64-bit
block count, rejects unsupported sector sizes and the READ CAPACITY(16)
sentinel, checks partition/LBA bounds and vector totals, and avoids a
driver panic for a failed open-count copy. Host regression:
`sh releasetools/test_usb_storage_limits.sh`.

This does not implement a native i386 xHCI host controller or 4Kn media.
Firmware USB file access to load the RAM installer is not proof of
post-ExitBootServices USB I/O. Once a native controller and block-service
boot profile exist, use the prebuilt HDD with:
`python3 releasetools/test_minix_uefi.py --usb-root IMAGE CODE VARS LOGDIR`.
The probe attaches only USB storage and rejects a RAM-root login. It is
opt-in, expected to fail until the missing controller and boot routing
are implemented; do not activate it in the current build. On actual
hardware also test unplug/replug, flush, and safe I/O error recovery
after installation, using a disposable USB drive.

### NVMe stage 0 (M12)
The wire helpers in minix/drivers/storage/nvme/nvme_wire.h are
driver-independent and not registered as a boot service. They validate
Identify Namespace geometry (initially 512-byte sectors without metadata),
encode bounded read/write commands without host struct layout assumptions,
and reject stale or mismatched completion records. The field layout follows
[NVM Express NVM Command Set 1.0e](https://nvmexpress.org/wp-content/uploads/NVM-Express-NVM-Command-Set-Specification-1.0e-2024.07.29-Ratified.pdf).
Run `sh releasetools/test_nvme_wire.sh` for host regressions.

Next stages: PCI discovery and MMIO mapping with restricted privileges;
controller reset with deadline and ownership of DMA buffers; admin and I/O
queues with phase wrap, interrupts and bounded timeout; PRP lists checked
against pinned DMA pages and controller transfer limits; blockdriver
registration, partition mapping and stable root identity; then RS restart
with outstanding I/O cancellation, queue reset and flush semantics. Never
reuse a stale DMA mapping or copy untrusted PRPs from a client. Keep these
functions in an isolated userspace driver, not the kernel. Completion
helpers do not replace the required DMA memory barriers.

`python3 releasetools/test_minix_uefi.py --nvme-root IMAGE CODE VARS LOGDIR`
is an opt-in acceptance gate with only the NVMe disk attached; RAM-root
login fails. Native boot is not implemented yet; keep this probe outside
default CI until the service and root routing exist.

### MBR safety before GPT mapping
The common blockdriver partition parser now uses 64-bit sector arithmetic
and validates each device range before transfer. It clears stale minors
on rescans, rejects invalid out-of-range entries rather than clipping
them, and does not expose a protective/hybrid MBR as a writable partition.
Extended partition chains are bounded, checked for cycles/overlaps and
published only after validation; chains above the existing four-logical
minor limit are refused instead of aliased. The current MINIX subpartition
format still uses absolute 32-bit LBA fields. Host fixtures compile the
actual driver parser against a mock block device:
`sh releasetools/test_blockdriver_mbr.sh`.

### GPT stage 2: common blockdriver partition mapping
The same read-only primary/backup validator is now shared by cdprobe
and libblockdriver. On a GPT disk the four existing primary minors
p0..p3 represent GPT table entries 1..4 directly, without sorting
or compacting holes. The service refuses an entire mapping if any
later slot is populated, since the current minor ABI cannot represent
it safely. Corruption, overlapping/duplicate entries and hybrid MBR
are refused. GPT partitions are exposed directly, not interpreted as
MINIX MBR containers with nested subpartitions. Initial support is
for 512-byte logical sectors, no GPT writes or GPT root handoff yet.
This makes a four-partition ESP/root/home/usr layout possible after
the installer and root identity stages are implemented. Host fixtures
verify valid mapping, holes, high-entry refusal and corruption through
the actual driver parser, plus existing MBR regressions.

### GPT stage 3: installed EFI identity handoff
An installed EFI loader now accepts either the MBR disk signature or a
GPT hard-drive device-path signature. The latter is the **unique ESP
partition GUID**, passed as raw lowercase hex in `rootesp`. The initial
ramdisk runs `cdprobe -P raw_esp_guid` across controller-0 disks, refuses
clones, malformed protective GPTs, wrong role layout, or missing identity,
and mounts the matching p1 directly. The MBR path remains unchanged.

For this first four-slot GPT profile the type GUIDs identify partition
roles, not filesystem types. These are provisional project-owned UUIDs,
not a claim of official MINIX GUID registration:

| Slot / minor | Purpose | Partition type GUID |
| --- | --- | --- |
| 1 / p0 | EFI System Partition | c12a7328-f81f-11d2-ba4b-00a0c93ec93b |
| 2 / p1 | MINIX root | 5e7d2e4b-4c60-4f60-88b4-09b296dd3ae2 |
| 3 / p2 | MINIX home | e1da1aa7-9378-4d63-930a-cbd4f610ef5c |
| 4 / p3 | MINIX usr | c6a1b676-7369-468e-a3f5-413b0b66ef87 |

Each entry also needs its own unique partition GUID and the disk needs
a unique disk GUID. A future GPT installer will write the profile and
the `# MINIX EFI GPT follow root disk` marker in fstab; startup then
changes only managed root/home/usr paths when the disk has moved. The
current MBR installer is unchanged, and the complete GPT installer and
end-to-end boot image remain to be built. Host tests use ordinary files,
exercise boot device-path decoding, duplicate GUID refusal, relocated
root resolution and GPT/MBR fstab rewriting.

### GPT stage 4: native partition-table writer

The i386 installation media now builds and ships `gptsetup`. It plans,
creates and inspects the fixed four-role profile. Sizes are in MiB on the
command line; output reports sectors (512 bytes) in ESP/root/home/usr
order, plus the raw ESP GUID for creation and inspection.

    gptsetup plan /dev/c0d1 128 1024 4096
    gptsetup inspect /dev/c0d1

The plan and inspect commands are read-only. Creation requires an explicit
matching confirmation path, positive root/home/minimum-usr sizes, an
unopened dedicated whole disk (DIOCOPENCT=1 while held open), and zero
metadata in the first and last MiB. Zero metadata alone is not proof
there are no old data blocks; never use creation on a disk with valuable
data. The helper accepts regular files for image tests; outside MINIX it
refuses physical block devices. It generates distinct random UUIDs,
aligns all four partitions to MiB boundaries, writes the backup then the
primary GPT with cache flushes, publishes the protective MBR last and
verifies the resulting layout by reading both GPT copies. There is no
automatic destructive recovery after a partial write or power loss.

The host regression suite checks independent CRC/geometry decoding,
read-only plans, clone-resistant random identifiers, rejection of
nonblank metadata/undersized disks and 64-bit LBAs on a sparse 3 TiB
image. This is partition-table support only; it is not evidence that
MFS, the installer or an actual controller can yet use a 3 TiB filesystem.

### GPT stage 5: fresh installation

Boot the new UEFI installation medium and run `setup -G /dev/c0dN`,
substituting the dedicated blank target disk. It follows the ordinary
distribution and filesystem prompts, requires at least 16 MiB for
/home, and asks for the exact disk path immediately before creating
the GPT. Do not select the installation medium or a disk with data.

The installer verifies the native partition minors against the new
GPT before formatting: p0 is the FAT32 ESP, p1 is /, p2 is /home, and
p3 is /usr. It does not create MBR subpartitions or install BIOS boot
code. The installed fstab records GPT root-disk identity policy.
The initial installer retains a conservative limit of 2^31-1
512-byte sectors (just below 1 TiB) until larger filesystem I/O is
validated in the guest. The standalone GPT writer supports larger
layouts, and devsize now reports 64-bit sector counts.

Existing GPT layouts are not overwritten by this fresh installation
mode. Use `setup -U` for the supported existing GPT layout (see stage 6).
The host fixtures cover the plan, confirmation and minor-size checks;
a complete QEMU install and boot is still required.


### GPT stage 6: reinstall without changing partition identity

`setup -U /dev/c0dN` detects the native GPT profile and rechecks both GPT
copies, the actual partition minors, existing FAT32 ESP, filesystem
capacity and mount table. It snapshots and compares the first and last
MiB (including all GPT GUIDs and partition geometry). It never recreates
the table. Both R and F retain the original partition sizes; R requires
a readable existing home and managed GPT fstab policy, and does not
format or mount home for archive extraction. F formats all three MINIX
filesystems, including home. If home cannot be verified, explicitly
choose F or cancel.

The ESP is backed up and checked before any formatting and compared
again immediately before the final update. Its previous contents are
saved in /usr/adm/minix-efi-previous.img, as in the MBR upgrade.
The table is checked again after the update. This is not transactional
root/usr rollback; a failed reinstall can leave these filesystems
incomplete. Keep a separate backup with any valuable data.

Host fixtures exercise the production GPT checks, refusal of mounted
or undersized targets, bad ESP or changed partition metadata, and the
existing ESP update/restore path. Full guest R/F reinstall and identity
preservation across reboot still require QEMU verification.

### GPT stage 7: opt-in QEMU acceptance matrix

With a GPT-capable UEFI USB installer image and QEMU/OVMF installed:

    python3 releasetools/test_minix_uefi.py --gpt --reinstall USB.img OVMF_CODE.fd OVMF_VARS.fd logs/gpt-R
    python3 releasetools/test_minix_uefi.py --gpt --reinstall --full-reinstall USB.img OVMF_CODE.fd OVMF_VARS.fd logs/gpt-F

Each run creates a new disposable 4 GiB raw SATA disk, installs with
setup -G, boots it without the installer, seeds markers on the three
MINIX filesystems, reinstalls with setup -U, checks both GPT copies
and ensures the entire reserved metadata regions are unchanged. It boots
the result on SATA slots 0, 1 and 3, checking the ESP GUID handoff,
root/home/usr mounts, home policy and removal of old root/usr markers.

The optional workflow_dispatch input gpt_reinstall selects R, F, both or
off (default). No push or PR trigger was added. The host fixtures validate
the independent image parser; guest acceptance still needs an actual
build and manual run.

### GPT stage 8: keep legacy partition editors away from GPT and EFI disks

Ordinary MBR-only setup runs a read-only `autopart -C /dev/cNdN`
check on its selected whole disk, once after selection and again before
the legacy bootstrap/partition writes. Both autopart and interactive
part also refuse editing if they find any protective GPT entry, either
standard GPT header signature (including damaged headers), or a valid
MBR containing an EFI partition. They refuse unsupported or unreadable
geometry; the native GPT-aware installer uses the dedicated -G/-U paths
instead. Automatic selection excludes these disks before displaying
regions. Use the whole disk when editing an ordinary MBR and navigate
into its partitions from there; opening a partition device directly
in the legacy editor is no longer supported.

The MBR tools retain a limit of 2^31-1 512-byte sectors because their
region arithmetic still uses signed int values. Opening and rechecking
the disk and comparing the original sector before saving prevent stale
table commits but do not constitute an exclusive lock against another
raw writer. These checks detect recognizable GPT metadata, not arbitrary
disk corruption or an erased partition table. They do not replace a
backup or prevent unrelated raw-write tools from modifying a disk.
Host tests cover protective/hybrid MBRs, EFI entries, damaged/absent MBR,
primary and backup GPT headers, short reads, large byte offsets,
unsupported sizes and stale metadata.

### Legacy automatic region selection: checked MBR extents

Before offering regions, autopart now validates that every populated
primary extent starts beyond the MBR, has positive size, is contained
in the real disk capacity and does not overlap another primary. A
nonempty partition table with an invalid MBR signature is rejected
instead of being automatically reset. Unknown CHS geometry is also
rejected: use expert repair on a backed-up disk.

Free ranges are computed and rounded using 64-bit half-open arithmetic
before conversion to the old signed sector representation. Gaps that
disappear during cylinder alignment are not offered. This retains the
first-track reserve and avoids wrapping tiny gaps near the signed
sector limit. The proposed table is validated again before writing.
Menu input is checked for integer overflow and trailing garbage.
The automatic editor still uses the conservative legacy disk cap;
the native GPT writer is not affected.

## M07: VM checked mapping ranges and self-unmap

The VM self-unmap path now decodes the request address before using
it. It validates the complete range and uses the offset within the
actual region rather than always deleting the region's prefix. Self
unmaps are asynchronous; unsupported interior splits are rejected
rather than allocating split metadata recursively in VM's allocator.

Checked rounding and exclusive-end arithmetic reject overflow in
mmap/munmap, file offsets, fixed mappings and brk growth. Fixed
unaligned requests are rejected before existing mappings can be
removed. The VM region selector checks gap bounds before adding
guard pages.

Host arithmetic fixtures: `sh releasetools/test_vm_checked_range.sh`.
Guest regression: `/usr/tests/minix-posix/test74 --invalid-range`, or
the isolated QEMU `--runtime-check vm-range` probe. It checks that
invalid requests fail without destroying an allocated mapping.
Actual guest and compiler stability still requires an end-to-end run.

### VM unmap ownership regression

A rejected partial unmap must not release physical references. Plain page-table
clearing now skips absent page tables rather than allocating them and clears
mapped entries before releasing the corresponding region references.
`test74 --unmap-ownership` checks a rejected contiguous-memory prefix,
subsequent allocation, and unmapping a sparse anonymous region. The CI probe
is `--runtime-check vm-unmap-ownership`. This does not make an unmap spanning
multiple independent regions transactional.
