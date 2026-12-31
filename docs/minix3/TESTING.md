# Test in QEMU and GitHub Actions

**English** | [Čeština](TESTING.cs.md)

[README](../../README.md) · [Build](BUILD.md) · [Installation](INSTALL.md) · [Troubleshooting](TROUBLESHOOTING.md) · [VirtIO](VIRTIO.md)

Verify boot from the actual image. To prove installation works, start with a blank virtual disk, install the system, then start a new VM without installation media. Do not pass QEMU's `-kernel` option: it bypasses the bootloader being tested.

## x86 migration review, 26 December 2026

Run from the source root on Linux x86-64 with GCC, AddressSanitizer,
GNU timeout and IA32 process support.

```sh
sh releasetools/test_netbsd11_models.sh
```

Use the environment setting `ELF32_RUNNER=qemu-i386` with qemu-user
when native IA32 execution is unavailable. Local diagnostics can use
`ELF32_RUNNER=compile` which reports SKIP. Require all seven PASS lines
in CI. A push to `qa/netbsd11-models-*` runs the focused workflow.
The branch preflight also invokes the script. No guest dependencies are added.

| Scope | Coverage |
| --- | --- |
| NetBSD libc | Portable sources in common/lib/libc/string and lib/libc/string. Each model and optimization checks the entire buffer for 12,544 memmove combinations plus memmem, strnstr, strnlen, strlcpy, strlcat, wcslcpy, wcslcat, wmemmove and swab. |
| MINIX libtimers | Production tmrs_settimer, tmrs_clrtimer and tmrs_exptimers across 32-bit tick wrap, rescheduling, cancellation and callback rearming. |
| Host checks | libcurses serialization version against shlib_version, exact-capacity wcslcat with ASan and VFS segment writes with simulated copies and an in-memory sink. Missing full and partial pages previously yielded 21 of 32 bytes. The test checks the next segment position too. |

Four ELF32/ELF64 binaries at -O2 and -Os use minimal substitute headers,
local helpers and Linux process exit. Both bcopy.c implementations run.
Separately qualify target SDKs, assembly selection, the dynamic linker,
service execution and installation.

### Architecture and evidence

- i386 `d09b027` passed [19 jobs in CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036)
  including BIOS, UEFI, install and reinstall, moved disk, VirtIO, SMP
  and packaging. This run predates these fixes. EFI x64 loads a 32-bit kernel.
- The later amd64 stack [PR #468](https://github.com/lukascernohorsky/minix3_upgrade/pull/468)
  compiles 166/166 tracked service/libsys/libexec sources under both IPC
  profiles. [PR #469](https://github.com/lukascernohorsky/minix3_upgrade/pull/469)
  adds the real native process and FPU layouts, and [PR #470](https://github.com/lukascernohorsky/minix3_upgrade/pull/470)
  adds actual GDT/TSS/IDT construction (203 local host markers).
  The later experimental [PR #499](https://github.com/lukascernohorsky/minix3_upgrade/pull/499)
  passed [AMD64 kernel objects CI #9](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52079105667) with native
  process tables, scheduler queues, IPC and PIT interrupts in a QEMU CPL3
  monitor. This is an experimental kernel boot, not a fully linked native
  release with RS/VM/VFS startup, login or installed ELF64 system.
- The latest focused [i386](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52014925104)
  and [amd64](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52014930429)
  runs exercised both data models. In the combined i386/amd64 candidate the
  stronger actual core loop is retained. The adapted fixture independently
  checks p_filesz versus p_memsz, full and partial failed-page holes, the
  exact copy addresses and lengths, a zero-file-size segment and an address
  above 4 GiB. The original loop fails this fixture. Locally five markers
  passed and both ELF32 variants compiled; ELF32 execution is unavailable
  on this host. The previous i386-focused hosted run passed all seven markers; the new
  combined candidate still requires all seven in a fresh hosted run.

### Priorities

1. **P0 ABI and security.** Keep i386 at 8 + 56 bytes. Separate amd64 SDKs,
   objects and images for 56 and 120 payload bytes. Complement ipc_wire.h
   and ipc.h checks with kernel startup profile verification, zeroed unused
   fields and tests rejecting stale endpoints and revoked grants after restart.
   Preserve kernel assignment of m_source.
2. **P0 reliability.** Handle read_write results in write_buf in
   minix/servers/vfs/coredump.c and test short writes and disk exhaustion.
   Restart a driver under RS during VM I/O. Record client completion, DMA
   and grant cleanup, recovery time and repeated failure with r_backoff
   in rs/manager.c. Use a disposable disk and independent recovery boot on hardware.
3. **P1 performance.** Blocking mini_send in minix/kernel/proc.c walks
   the sender queue. Compare direct delivery and 1/8/32 contending clients
   on the same CPU and build. Record throughput, p50, p99, p99.9 and maximum.
   Test unlink, cancellation and selective receive before adding a tail
   pointer. The 16-byte amd64 ipc.h alignment does not ensure a 64-byte
   boundary. Measure both profiles before selecting a default.
4. **P1 real time.** sched/schedule.c lowers priority after quantum
   exhaustion and gradually restores it every five seconds. kernel/clock.c
   invokes tmrs_exptimers on the BSP and tmrs_exp.c drains all due callbacks.
   Measure IRQ to driver, service and client latency and deadline misses
   on hardware under simultaneous timers, disk and network load. Bound callback
   work and defer lengthy operations to services. Test an optional fixed-priority
   policy with CPU budgets and priority inversion control for RS and VM
   starvation. Hard real-time guarantees require proven blocking and response bounds.

## Prepare the host

Run the commands in Bash from the repository root with images from the same build. Extract and verify any downloaded artifacts first. The reference commands use QEMU on Ubuntu. Elsewhere, substitute a matching OVMF CODE/VARS pair of the same firmware variant and size. Do not copy VARS from a running VM or point QEMU at the master VARS template for writes.

```bash
set -euo pipefail
export LC_ALL=C TZ=UTC
work=$(mktemp -d)
echo "Test results: $work"
fw_code=/usr/share/OVMF/OVMF_CODE_4M.fd
fw_vars=/usr/share/OVMF/OVMF_VARS_4M.fd
test -r "$fw_code"
test -r "$fw_vars"
```

Keep the temporary directory until you have reviewed the logs. Remove only that exact test directory when finished.

## 1. Boot the BIOS and UEFI images

```bash
MINIX_BOOT_JOBS=1 python3 releasetools/test_minix_bios.py

cp "$fw_vars" "$work/hdd-vars.fd"
python3 releasetools/test_minix_uefi.py minix_x86_uefi.img \
  "$fw_code" "$work/hdd-vars.fd" "$work/uefi-hdd"

cp "$fw_vars" "$work/cd-vars.fd"
python3 releasetools/test_minix_uefi.py --cdrom minix_x86_uefi.iso \
  "$fw_code" "$work/cd-vars.fd" "$work/uefi-cd"
```

The UEFI harness uses the serial console; it selects the appropriate mode from the unified USB boot menu. To require the same ACPI handoff and RTC checks as the current workflow, set `export MINIX_REQUIRE_UEFI_ACPI=1 MINIX_REQUIRE_RTC=1` before running the harness. Run this additional check for actual UEFI installation from ISO and installer safeguards:

```bash
mkdir -p "$work/cd-install"
TMPDIR="$work" bash releasetools/ci_test_minix_uefi_install.sh \
  minix_x86_uefi.iso "$fw_code" "$fw_vars" "$work/cd-install"
```

## 2. Clean USB-to-SATA/AHCI installation

The unified USB image lets the test harness drive the interactive installer. The target must be a new 4 GiB raw file, not a physical device. The harness installs without a CD, then starts MINIX from the resulting disk alone.

```bash
truncate -s 4G "$work/sata.img"
cp "$fw_vars" "$work/install-vars.fd"
python3 releasetools/test_minix_uefi.py \
  --install-to "$work/sata.img" --usb-install minix_x86_usb.img \
  "$fw_code" "$work/install-vars.fd" "$work/usb-install"

cp "$fw_vars" "$work/installed-vars.fd"
python3 releasetools/test_minix_uefi.py --installed --ahci "$work/sata.img" \
  "$fw_code" "$work/installed-vars.fd" "$work/installed-ahci"
```

`--installed --ahci` checks login and the installed environment, including POSIX tests. For a separate clean GPT test, create a **different** blank file and add `--gpt` to both the installation command and the subsequent installed-boot command. `--storage-only` runs narrower storage checks and does not replace the POSIX suite.

### Display console

```bash
cp "$fw_vars" "$work/display-vars.fd"
python3 releasetools/test_minix_uefi_display.py minix_x86_usb.img \
  "$fw_code" "$work/display-vars.fd" "$work/usb-display"
```

This checks visible boot and emulated keyboard from the same image. To test the installed SATA console, first complete the clean install in section 2, then use an independent copy:

```bash
cp --sparse=always "$work/sata.img" "$work/sata-display.img"
cp "$fw_vars" "$work/sata-display-vars.fd"
python3 releasetools/test_minix_uefi_display.py --sata "$work/sata-display.img" \
  "$fw_code" "$work/sata-display-vars.fd" "$work/sata-display"
```

This is not a physical keyboard or USB HID test.

## 3. Reinstall and boot with the disk moved

Each command creates **its own** disposable disk, performs an initial installation and boot, reinstalls, and boots again after moving the disk. Do not run these tests on physical storage. The harness makes its own copies of the OVMF VARS template.

```bash
TMPDIR="$work" python3 releasetools/test_minix_uefi.py \
  --reinstall minix_x86_usb.img "$fw_code" "$fw_vars" "$work/mbr-reinstall"

TMPDIR="$work" python3 releasetools/test_minix_uefi.py \
  --gpt --reinstall minix_x86_usb.img "$fw_code" "$fw_vars" "$work/gpt-reinstall-R"

TMPDIR="$work" python3 releasetools/test_minix_uefi.py \
  --gpt --reinstall --full-reinstall minix_x86_usb.img \
  "$fw_code" "$fw_vars" "$work/gpt-reinstall-F"
```

The first command tests MBR; the second tests GPT preserving `/home`; the third tests GPT formatting `/home`. These commands reinstall the same build. To test upgrades between two actual builds, supply an older compatible USB image through `--upgrade-from` with `--reinstall`.

## 4. Isolate runtime failures

If boot succeeds but `cc`, `ldd` or memory-management tests fail, run a targeted check on the installed SATA image:

```bash
cp "$fw_vars" "$work/runtime-vars.fd"
python3 releasetools/test_minix_uefi.py --installed --ahci \
  --runtime-check cc-version --runtime-memory 2048 "$work/sata.img" \
  "$fw_code" "$work/runtime-vars.fd" "$work/cc-version"
```

The full workflow also checks `ldd-cc`, `compile-run`, `isolation`, `vm-prefix`, `vm-range` and `vm-unmap-ownership`. Use a fresh VARS copy and log directory for each run. These checks do not replace installation, boot or display tests.

## 5. Extended runtime tests

Use an SMP-enabled build (see the build guide) and a clean installed SATA disk:

```bash
python3 releasetools/qa_minix_runtime.py --additional-only --smp \
  "$work/sata.img" minix_x86_uefi.img "$fw_code" "$fw_vars" \
  "$work/extended-runtime"
```

This checks static compilation within MINIX, C++, parallel VM, real random service restart, ACPI poweroff, SMP with 2/4/8 CPUs and SMP stress. After restart the random service may temporarily return EAGAIN until sufficient entropy is collected; the test uses bounded waiting without bypassing that check.

## 6. Read the GitHub Actions results

- The [verified workflow](https://github.com/lukascernohorsky/minix3_upgrade/blob/d09b02788905222dfb03b734664ea35222aa2b03/.github/workflows/minix-e2e.yml) selects all 19 jobs on `test/full-e2e` or manual `full=true`, including extended runtime, BIOS USB and VirtIO. Ubuntu 24.04 uses a matching 4 MiB OVMF CODE/VARS pair; the first qualification attempt #107 stopped before compilation.
- BIOS, standalone UEFI HDD and secondary UEFI installation run in parallel from one build. The separate primary UEFI job first boots the ISO, then runs the independent confirmation refusal and the actual installation. It exports only a successful pristine installed disk; each of the IDE, AHCI and partitioned/mounted-refusal followup jobs downloads its own checksum-verified 4 GiB snapshot. IDE storage and full tests both run; AHCI full tests still depend on its storage boot; each refusal uses a separate writable disk copy. Each followup verifies the original private snapshot remained unchanged. A failed installation never exports a disk; a failed confirmation refusal still allows followup diagnosis if the real install succeeded, but cannot pass acceptance. Other independent lanes cover USB-to-SATA, MBR, GPT R/F, installed SATA runtime, both display/keyboard checks and extended runtime. **Require each selected MINIX test lane** now requires all three boot job groups (`boot`, `uefi-primary-install`, `uefi-primary-followup`), including all matrix members. `skipped` is not a passing test. The complete plan expands from 19 to 23 jobs, with no removed scenario or reduced timeout.
- The previous full CI #127 (19/19, stable/master `6677cd4997a20e1d7e8da90b09ed70b63314c8cc`) measured 1,684 s for the sequential primary UEFI lane, 1,426 s for cross-tools and 1,564 s for release. The new critical path is primary ISO/install plus the longest independently scheduled followup, including snapshot transfer and queue overhead; actual elapsed time must be measured by the next hosted run. The same QEMU TCG reference, OVMF pair and guest checks remain. No build cache identities or validation were weakened: the conservative keys include workflow changes, host inventory and exact source identities, so the first changed workflow may rebuild tools. Repeated runs from the same integration branch may reuse only a validated exact toolchain cache with the existing key/executable checks; full CI still does not reuse cached release images. Host/runner changes or cache eviction can require rebuilding.
- [Reference CI #105](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51322905113) passed 19/19 at `ef00fc4`; [#106](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51347132384) passed all OS test lanes and acceptance, but packaging was cancelled. [#107](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51464060550) failed at the pre-build reinstall-matrix fixture (expected `OVMF_CODE.fd`/`OVMF_VARS.fd`, actual `_4M.fd` pair). Acceptance correctly failed and runtime lanes were skipped in #107. After correcting that fixture, [CI #108](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51468138953) passed all 19 jobs at `a205a77`, including final acceptance and packaging, and became `stable/ci-2026-12-24-108`. [CI #109](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51661558606) then passed all 19 jobs at `490ccdc`, including experimental BIOS USB/Atom N270, both VirtIO lanes and all acceptance and packaging jobs, and became `stable/ci-2026-12-24-109` (prior stable/master reference). [CI #110](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51760681576) then passed 19/19 at 49265029 and became the previous stable/master reference. [CI #111](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51811988181) stopped in a stale pre-build test fixture; [CI #112](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51813973685) stopped on a target Clang missing-field-initializer error. After correcting both, [CI #113](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51819246357) passed all 19 jobs at `02bdacd1`, including the 27-group preflight, all required runtime lanes and final image packaging. It became the previous stable/master reference (`stable/ci-2026-12-25-113`). [CI #114](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51923240051) failed at the DDEKit callback type after building and installing the production libc. After correcting that call without changing its ABI, [CI #115](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51925713161) passed 19/19 at `0f8d55b`, including all five shared build-integrity checks, acceptance and final packaging. It became the previous stable/master reference (`stable/ci-2026-12-26-115`). [CI #116](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51947463282) compiled and installed the release but rejected the missing utility_helpers.h release-set entry. [CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036) passed all 19 jobs at `d09b027` after correcting the minix-comp list and adding the early exact header check. It was an earlier stable/master reference (`stable/ci-2026-12-26-117`). The latest verified baseline is CI #127 above; this new lane split is not yet a hosted qualification. Physical Eee PC and bhyve/Xen guest boot remain unverified.
- Logs are in `minix-build-diagnostics` and per-lane `minix-*-diagnostics` (e.g. `minix-boot-bios-diagnostics`, `minix-boot-uefi-diagnostics` (standalone HDD), `minix-uefi-primary-install-diagnostics`, `minix-uefi-primary-{ide,ahci,guards}-diagnostics`, `minix-extended-runtime-diagnostics`). Record the first concrete failure, revision, scenario and output.
- Physical PC verification still requires independent checks of boot, keyboard, display, SATA detection and installation followed by boot without the installation medium.

## Virtualization qualification order

1. **QEMU** is the required reference (SeaBIOS/OVMF, emulated IDE/AHCI, existing VirtIO and network tests). Keep the native boot and no-install-media checks as the acceptance baseline.
2. **bhyve on FreeBSD**: compare the same verified UEFI HDD image copied to disposable files, with 1 then 2 vCPUs. Start with legacy-compatible VirtIO and contrast it with emulated AHCI. The test launcher never attaches the source image for writes. For AHCI the guest boot entry must select `ahci=yes`; the launcher doesn't modify boot parameters. Verify the actual root mounts, login, I/O, CPU count and shutdown rather than just a firmware banner.

   ```sh
   sudo sh releasetools/boot_minix_bhyve.sh minix_x86_uefi.img /path/to/BHYVE_UEFI.fd 1 virtio-blk
   sudo sh releasetools/boot_minix_bhyve.sh minix_x86_uefi.img /path/to/BHYVE_UEFI.fd 2 ahci-hd
   ```

   See [bhyve(8)](https://man.freebsd.org/cgi/man.cgi?apropos=0&query=bhyve&sektion=8).
3. **Xen HVM**: first use emulated IDE with SeaBIOS, then AHCI with OVMF, matching the image and guest controller configuration. The generator makes a private writable copy, no network adapters or passthrough, and a loopback-only VNC console. It does not start a domain:

   ```sh
   python3 releasetools/prepare_minix_xen.py minix_x86.img /tmp/minix-xen-bios
   python3 releasetools/prepare_minix_xen.py minix_x86_uefi.img /tmp/minix-xen-uefi --firmware ovmf --controller ahci --cpus 2
   ```

   Review each generated `minix.cfg` before using `xl create /tmp/minix-xen-bios/minix.cfg` on a Xen control domain. Use the domain's local VNC or serial console and record the boot and runtime checks. Only remove the test copy after its domain has stopped. See the [Xen HVM configuration](https://xenbits.xen.org/docs/4.19-testing/man/xl.cfg.5.html) and [disk syntax](https://xenbits.xen.org/docs/4.17-testing/man/xl-disk-configuration.5.html). Xen PV/PVH requires separate guest support; this is not a PV/PVH implementation.
4. Other BSD host hypervisors: use the same boot, root disk, basic I/O and service recovery verdicts before adding a host-specific test lane.

Host-only fixture checks for bhyve launcher and Xen configuration generation run in normal CI. They are **not** a substitute for actually booting these VMs on FreeBSD or a Xen host. No real bhyve/Xen test is claimed by this change.

## Local offline driver diagnostics preflight

On an x86-64 development host with a C compiler supporting UBSan, GNU
binutils and the MINIX source headers, run:

```sh
sh releasetools/test_offline_driver_diagnostics.sh
sh releasetools/test_offline_driver_diagnostics.sh --amd64-tree ../minix-amd64-port
```

The same 27-group CPU-only preflight is mandatory in the full Ubuntu CI
harness before the build. It runs USB2, ACPI battery/adapter/lid/thermal,
Elantech, HDA, GMA945 and Ralink metadata, USB2 audio/camera/power and HDA
reports in normal and UBSan modes, retaining i386 object gates, raw artifact
checksums and Eee PC operator-record validation. An explicit native amd64
header tree adds ELF64 target object checks; without those headers, ELF64
host fixtures are not a native target build. The preflight stops at the
first failure. It invokes no hardware or VM and does not qualify physical
drivers, guest boot or full release. ALE, NVMe and trace checks remain
separate mandatory harness checks. The host-independent FreeBSD version
predicate regression also runs here; it does not qualify a FreeBSD host.

## FreeBSD host build

The independent experimental i386 build on FreeBSD 15.2-RELEASE amd64 is
described in [BUILD](BUILD.md#experimental-native-freebsd-host-build).
It is opt-in and does not change the qualified 19-job Ubuntu reference
or establish FreeBSD host build success before real execution.

## Debian 13 host build

The opt-in Debian 13 amd64 userspace build shares the i386 build
stages with FreeBSD; see [BUILD](BUILD.md#experimental-debian-13-host-build).
It does not change the Ubuntu end-to-end workflow.

The `preflight` scope on both hosts tests the shell and real native
C/C++ ELF64 executables. It is not a MINIX build; bootstrap and later
stages are separate gates.

The Elantech component in the offline preflight also executes
`elantech-report` on illustrative fixed profiles in normal and UBSan
modes; it checks target ELF32/ELF64 report links when headers are
available. No touchpad or motion events are involved.

The individual tools can also be exercised separately from the combined preflight:

```sh
make -C releasetools/usb2-power-report check
sh releasetools/test_gma945_metadata.sh --amd64-tree ../minix-amd64-port
GMA945_UBSAN=1 sh releasetools/test_gma945_metadata.sh --amd64-tree ../minix-amd64-port
```

The [USB power report](../../releasetools/usb2-power-report/README.md)
and [GMA945 report](../../releasetools/gma945-report/README.md) describe
synthetic profiles only. These development tests do not alter the
qualification of stable #117 or substitute for full CI on their exact
integrated candidate.

Physical Eee PC: [QA checklist](EEE1000H-QA.md).

Test integrity: full CI acceptance independently requires every
runtime lane and the image packaging plan, even when the build's
selection output is syntactically valid but incomplete. The acceptance
evaluator is regression-tested on synthetic results including omitted
lanes, skipped/failed/cancelled jobs and targeted USB. BIOS installed-disk
checks require live MFS mounts at root, /usr and /home; the UEFI USB
installer must report bootramdisk=1. Packaging fails if any of the four
required raw images is absent. These checks were included in the fully successful CI #117 (19/19).

### Installed SATA image evidence (proposed i386 CI gate)

For the clean 4 GiB USB-to-SATA installation, the host verifier reads
the whole-disk MBR, nested MINIX root/home/usr partition table, MFS V3
metadata (4096-byte blocks, known geometry, allocated root inode and
first allocated root directory zone, `.` and `..`) and compares the
entire 64 MiB installed ESP byte-for-byte with the payload from the
same release ISO. The check runs before saving the installed snapshot
and after restoring it for existing runtime/display lanes. It neither
mounts nor writes the image, opens real devices, nor replaces full fsck,
guest boot or physical device qualification.

```sh
sh releasetools/test_verify_minix_installed_sata.sh
# Optional real host-built MINIX formatter, writing only synthetic fixtures:
MFS_MKFS=/absolute/path/to/host/mkfs.mfs sh releasetools/test_verify_minix_installed_sata.sh
```

The test's positive regular-file fixture is not a guest installation.
The latest stable i386 #123 (19/19) predates this additional gate; it
must be qualified separately with the next approved full CI.

### ATA/IDE task-file compatibility

The active `at_wini` SATA-in-IDE-compatibility-mode service retains
full 48-bit LBA values and writes extended task-file high/low register
groups in order. It accepts logical 512-byte sectors (including 512e),
and reports unsupported native 4096-byte logical sectors rather than
assuming a 512-byte geometry. These changes do not qualify AHCI, physical
SSD installation, partitioning or filesystems above 2 TiB.

```sh
ATA_TASKFILE_UBSAN=1 sh releasetools/test_ata_taskfile.sh
```

The test compiles the production task-file core, runs its ordinary opcode,
sector count and address fixtures plus mocked production IDENTIFY,
CHS/ATAPI and register I/O sequences, and compiles actual i386 UP/SMP driver
objects against the selected legacy 56-byte IPC SDK. No physical device
is opened. On hosts that cannot execute ELF32, explicitly set
`ATA_TASKFILE_ELF32_COMPILE_ONLY=1`; this only links the separate ELF32
arithmetic fixture, and is not evidence that it ran. The full CI lane
must run it without that option.

### Legacy USB mass storage (native i386 service)

The legacy DDEKit USB storage service uses shared machine-independent
USB2 descriptor and BOT/SCSI helpers to select a complete bulk IN/OUT
pair for the claimed default interface. It checks command/data/status
completion and uses READ CAPACITY's original 512-byte logical geometry
for LUN0 independently of the selected partition. Detach discards the old
capacity and endpoint state; a newly attached medium must be identified
after old open counts drain. Native 4Kn and additional LUNs are not
supported by this legacy service.

```sh
sh releasetools/test_usb_storage_limits.sh
USB_STORAGE_UBSAN=1 USB_STORAGE_TARGET_COMPILE=1 sh releasetools/test_usb_storage_limits.sh
```

These ordinary host fixtures execute production SCSI/BOT helpers and
mock the actual service's URB, enumeration and media callbacks entirely
in memory. The second command also builds 12 actual ELF32 i386 UP/SMP
objects with the legacy 56-byte IPC SDK and verifies both partial links.
Neither command accesses a physical disk. The work does not implement
cancellation of DDEKit URBs that never complete and does not qualify
physical hotplug, controller operation or native USB boot on Eee 1000H.

## HTTP server functional test (bozohttpd)

The imported NetBSD `libexec/httpd` is reached through the normal `libexec`
build. Its MINIX program is `/usr/libexec/bozohttpd`, with the `httpd`
alias; the production makefile links crypt, Lua, math, SSL and crypto.
Both HTTP entries in the shipped `/etc/inetd.conf` remain commented out.
No test starts inetd, binds a listening socket, modifies the configuration,
or serves an external client. Postfix is not included (`MKPOSTFIX=no`).

On an Ubuntu build host with a C compiler, make, OpenSSL development files,
libcrypt development files and the `openssl` command, run:

```sh
sh releasetools/test_bozohttpd_host.sh
```

This builds the actual imported source with its portable `Makefile.boot`
(Lua disabled in this host profile), verifies GET and HEAD status, exact
content length/type and body behavior, and rejects seven benign incorrect
response controls. HTTPS uses a private Unix socketpair, a fresh local
certificate, peer/hostname verification and TLS 1.2 or newer. This is
**host evidence, not MINIX HTTPS or Lua qualification**.

The complete fresh release additionally verifies the staged i386 ELF32
executable and its installed alias. The installed SATA CI then exercises the
same shell HTTP fixture against the actual installed MINIX executable in the
already existing full guest boot, not a separate boot or a host replacement.
To repeat on a disposable installed SATA snapshot, use the normal installed
UEFI harness with the additional `--httpd-check` flag:

```sh
cp "$fw_vars" "$work/httpd-vars.fd"
python3 releasetools/test_minix_uefi.py --installed --ahci --httpd-check \
  "$work/installed-sata.img" "$fw_code" "$work/httpd-vars.fd" "$work/httpd"
```

Replace `installed-sata.img` with the actual disposable installed disk from
this build. Success includes `MINIX_BOZOHTTPD_HTTP_OK` and a successful
runtime exit acknowledged by the guest. The standalone shell probe can
also be copied to an installed MINIX guest and run as `sh test_bozohttpd_http.sh`
without starting a daemon. Guest HTTPS, Lua, networking, concurrent
requests and a security qualification remain separate, unverified gates.

The host checks also parse the six startup scripts with `sh -n`. The no-op
in the quiet early-clock branch of `etc/rc` fixes its previously empty
conditional body without changing startup output. Syntax checking does
not execute any startup script.

### VirtIO SCSI writeback diagnostics

Full i386 CI 138 verified the network and RNG stages for both PCI
transports, but the cached write to the dedicated virtual SCSI scratch
disk reported an I/O error during filesystem writeback and subsequent
readback failed. A successful dd byte count is not evidence that the disk
write completed. The driver now identifies the first failing command or
copy stage, using only operation, result and bounded size/status metadata.
Existing completion checks, reset ordering and write retry policy are
unchanged. The host fixture also checks failed ordinary write status
propagation. Actual device I/O remains unqualified until the guest
readback succeeds.
