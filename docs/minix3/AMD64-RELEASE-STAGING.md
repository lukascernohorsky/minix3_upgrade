# Native AMD64 userland: installation staging evidence

[Czech](AMD64-RELEASE-STAGING.cs.md)

The native AMD64 port remains behind the `build.sh` release qualification
check. The following is an offline prerequisite for installation media, not
a general release, successful boot, or physical installation. It never
runs the staged target programs and does not write a disk device.

The shell-root staging tool checks one exact compact or extended IPC profile
record (56/120-byte payload), and rejects an explicitly requested different
profile. Each input and stripped output must be a regular ELF64 little-
endian AMD64 static executable with the MINIX identity note and complete
file-backed load segments. Stripping must preserve the program-header table,
entry and mapped bytes, except the ELF section-directory fields. These
checks do not by themselves prove the IPC ABI of each independently supplied
file: use the userland artifacts from one matching build, not a mixed set.

A stage is prepared in a private sibling directory, with a publisher lock,
and renamed to `install` only after all checks finish. Any failed tool or
verification leaves no partial installation directory and removes its own
lock. A pre-existing `install` directory is never overwritten. The caller
must keep the source directory immutable while staging. A lock from a
forcibly terminated process requires operator review; do not remove a lock
while a publisher is active.

For previously built, matching IPC56 and IPC120 userland directories from
our native startup qualification, containing all 21 ordinary ELF files:

```sh
sh releasetools/test_stage_amd64_shell_root.sh /build/amd64-56 /build/amd64-120
```

This runs real host stripping and inspection, verifies both profile outputs
and rejects opposite profiles, malformed or foreign ELF files, symlinks,
ambiguous profile records, concurrent publishers and a normal host-tool
failure. The earlier stage left incomplete output on the same tool failure.
The ordinary libexec host preflight also maps all 21 stripped images in
both profiles, including the twelve startup utilities. The x86 build matrix
routes the optional startup tools only into AMD64 lanes; the i386 lane and
minimal image use their existing inputs. No login account data is needed
by the staging or loader tests.

The isolated AMD64 CI #39 boot on both IPC profiles verified ordinary
login to a native shell and an independent `id -u` result of 1001.
This was a disposable staged image, not a released installation.

A complete native `build.sh` distribution, release-media UEFI login and terminal
interaction, installation from a prepared ISO/IMG to a clean virtual SATA
disk, and boot from the installed disk still require separate qualification.

## Native diagnostic commands in the opt-in startup image

The existing NetBSD-derived `id`, `uname` and `fmt` applications are now
compiled from their real Makefile-selected sources, linked with the native
CSU/libc archive prefix and installed as `/usr/bin/id`, `/usr/bin/uname`
and `/usr/bin/fmt`. The latter also provides the formatter used by the rc
failure report; its shared mail-headline source includes the parser's own
`def.h` in fmt builds rather than accidentally relying on the unrelated
POSIX `glob.h` when the imported mail-specific header is absent. The mail
program branch is unchanged. The ordinary parser machine code is unchanged
in the tested i386 and both AMD64 data models.

The expanded qualification image requires 128 inodes (two inode-table
blocks) and retains the 16-block data reserve. The independent filesystem
checker verifies each new executable at its exact path, permissions and
byte contents, and all eleven startup file substitution controls. Both IPC
profiles locally produced deterministic 3,870,720-byte images with a
synthetic format-only account fixture, never used for authentication. The
original small image remains 524,288 bytes and the login image without the
optional tools remains 2,387,968 bytes in this local build. The real compiled
`id`, `uname` and `fmt` ELF32 source objects also compile on the legacy
profile; guest execution is still separate.

After an actual login, the next guest qualification must verify `id -u`
reports the expected login UID, `uname -a` reports MINIX and its native
machine architecture, and `fmt` correctly formats ordinary text. No guest
execution, login or successful release is inferred from static linking,
image inspection or the host libexec mapping model.

The expanded root was also embedded in the real qualification MEMORY
executable and checked with all twelve real boot images. The local loader
plan used 3,372/3,584 pages with IPC56 and 3,492/3,584 with IPC120, including
352 pages of service tables. The current reserve was not enlarged; the
remaining margins of 212 and 92 pages must be rechecked in every subsequent
combined build. These are local loader-plan results, not runtime evidence.

In the combined MFS and VM fork correction candidate, the actual repeated
expanded-root loader checks used 3,366/3,584 and 3,486/3,584 pages,
respectively (218 and 98 pages remain). The earlier isolated measurements
above are retained for comparison.

### Native sysctl utility

The optional AMD64 startup package includes the original NetBSD-derived
`/sbin/sysctl` and its normal native host-operations source, using the
existing MINIX libc/MIB interface. The temporary header view uses the
shared x86 CPU constants and official imported networking declarations;
no host headers or dummy sysctl responses are used. The existing checked
string and unsigned conversion libc providers are compiled as real source
objects. The independent root image inventory verifies `/sbin/sysctl`
with its actual executable bytes; legacy image variants retain their
previous layout. Runtime availability of individual MIB nodes and a
successful invocation must still be verified in the guest. The standard
configuration fallback for an unavailable `kern.boothowto` is unchanged.

Both IPC56 and IPC120 host builds linked the native `sysctl` with
zero unresolved imports. The staging and independent load-plan tests
accepted all 21 executables; the two expanded MFS images each contain
4,046,848 bytes, including the preserved 16-block reserve, and all twelve
ordinary startup-file substitution checks passed. These are local build
and image results with test-only account metadata, not actual execution
of sysctl or a successful guest startup. CI completion remains strict.

## Installed architecture prerequisites

The AMD64 public header stage now installs the native `machine/ipcconst.h`
and `machine/memory.h` with exact release-set entries. The IPC gate
constants are sourced from the architecture header, not duplicated in the
shared IPC wire header. The memory landmarks describe traditional PC I/O
and low physical addresses only; they grant no access and do not claim BIOS
availability. The i386 physical ceiling is intentionally absent on AMD64;
the actual physical-address width and usable memory are runtime properties.
The release qualification guard remains in effect.

## Deterministic installation input inventory

Each published shell root stage now contains `inventory.sha256`, generated
from the exact profile record and each stripped ELF. Records contain SHA-256,
byte count and fixed filename, with executable names sorted in the C locale.
The stage writer checks the inventory before publishing it; the ordinary
loader preflight and qualification ramdisk builder independently regenerate
it from their expected application lists before using the stage. An absent
or inconsistent inventory is an error. Re-staging the same immutable
inputs yields identical inventory bytes. This detects accidental stage drift;
it does not authenticate a publisher or prove the architecture ABI of
independently supplied binaries. Neither full release packaging nor SATA
installation is qualified here.

For ordinary previously built IPC56 and IPC120 login-root sets (without
the optional startup programs), test the actual staging and inventory path:

```sh
sh releasetools/test_amd64_shell_stage_inventory.sh /build/amd64-56 /build/amd64-120
```

The production runcom build deliberately creates an intermediate three-program
ramdisk from its full 33-program published stage. The stage profile is now
passed independently of the selected root subset. Both the intermediate and
final consumers still verify every published program; a change or missing
file outside the small subset is rejected. The host profile test uses inert
bytes for compact, login and full stages, not executable or guest evidence.

## Separate native installation utilities

The shared setup script now derives its media directory from the native
MIB's `uname -m` result, accepting precisely `i386` and `amd64`.
It selects the corresponding `/<machine>/binary/sets` and ESP payload;
there is no fallback to another architecture. Until the native AMD64 BIOS
path is qualified, the menu requires an explicit UEFI setup mode (`-E`,
`-G` or `-U`) and does not copy the legacy i386 BIOS boot monitor. This
is a temporary implementation/qualification restriction, not a CPU or
firmware requirement of AMD64. This is not authorization to release AMD64
media. The existing mounted-disk, blank-disk, layout, confirmation,
archive integrity and ESP readback checks are unchanged.

The optional native startup build, with `X86_INSTALL_UTILITIES=yes`, now
also compiles and statically links the original Makefile-selected
`devsize`, `partition`, `repartition`, `gptsetup` and MFS V3
`mkfs.mfsv3` sources. The missing providers are real in-tree libc
`strtoull`, `fgetc` and MINIX `minix_sizeup`. The two inode diagnostics
in mkfs use an explicitly converted `uintmax_t` so their format is correct
on both data models. These five tools deliberately stay out of the
bounded RAM-root stage and are not executed against any device by this
qualification.

After an opt-in native userland build, the same transactional ELF
stripping and exact inventory checks can prepare a second directory:

```sh
sh releasetools/stage_amd64_shell_root.sh --installer /build/userland
sh releasetools/test_amd64_install_stage.sh /build/userland
sh releasetools/test_amd64_userland_loader.sh --installer /build/sdk /build/userland/install-tools
```

The `install-tools` directory contains the eleven verified ELF inputs
and their ABI profile/inventory, not a fully installed tree, a release
set, or an installation ISO. The normal `install` directory has the
unchanged RAM-root application inventory. The release Makefiles install
the first four under `/usr/bin` and mkfs as `/usr/sbin/mkfs.mfsv3`, with
the existing `/sbin/mkfs.mfs` and `/usr/sbin/newfs_mfs` links.

The installed disk evidence tool also accepts
`--iso --arch amd64 INSTALLED_SATA_IMAGE RELEASE_ISO` to compare the
corresponding Rock Ridge ESP payload. Its original i386 default and
all raw partition, MFS and complete ESP checks are retained. The host
matrix tests a wrong architecture, a missing i386 or AMD64 path, and
byte mismatch. This checker still covers the existing clean 4 GiB
MBR setup layout, not arbitrary disk layouts or the GPT install mode.

The development RAM boot, real privileged service lifecycle,
SATA/DMA admission and storage-root initialization, complete build.sh
release and installation media, and reboot from the installed disk
are independent runtime/release qualification gates. In particular,
this tool staging does not implement native VM live update
(`pt_ptmap`) or dynamic RS service fork.

Local verification: actual NBMake installer object recipes and their
installation paths pass for ELF32/IPC56, ELF64/IPC56 and ELF64/IPC120.
All five actual ELF64 executables have no remaining strong imports and
pass constructor/segment checks, separate deterministic staging and
the host native libexec load planner in both IPC profiles. The ordinary
installer guard tests pass, and the 4 GiB host evidence regression
passes 55 controls, including three MFS filesystems created by the actual
host mkfs. The local ISO extraction protocol uses an inert fixture
because xorriso is not installed; no ISO or installed guest boot is
claimed.

## AMD64 BIOS and UEFI qualification

Both firmware paths are targets for the same native AMD64 system. The
existing NetBSD-derived BIOS boot chain reaches a 32-bit protected-mode
Multiboot entry; the isolated native AMD64 EFI chain instead constructs
the versioned `amd64_native_handoff` and enters the 64-bit kernel.
The BIOS path uses a native handoff adapter, not an i386 userland or
kernel. The separate `bootloader/Makefile.bios` links the native shim via
NBMake, using the original NetBSD memory functions, then wraps its low
entry in an ELF32 Multiboot transport envelope. Only the initial entry
executes in 32-bit protected mode; after checking CPU support it enables
long mode and NX. Its temporary identity root is supervisor-only, with
read-only executable shim text and non-executable writable data. The
shared ELF64 loader creates the final root with the usual RX/R/RW rules.

The BIOS adapter consumes the exact size-prefixed original Multiboot E820
records produced by the existing NetBSD BIOS loader, not a native LP64
Multiboot structure. It rejects truncated, ambiguous, overlapping or
out-of-range maps and claims. Only complete RAM pages above 1 MiB are
considered available; unknown types and partial pages are withheld. ACPI
reclaim and NVS pages remain typed and excluded from allocation. Explicit,
disjoint owned ranges must be wholly within validated RAM; an occupied
module, table or native kernel destination cannot be treated as unclaimed
available RAM. Already copied bootloader metadata is abandoned before
allocating destinations. No EFI map or ExitBootServices result is invented.

Local QEMU/SeaBIOS direct Multiboot tests pass the actual long-mode entry,
owned native root, CR3, stack and BSS handoff checks for IPC56 and IPC120.
Both locally built, **uninstrumented** NBMake production kernels also
boot with twelve real native service executables and the prior CI-tested
RAM userland to the `Minix/amd64 ... login:` prompt. This is stronger
than an ELF link or a handoff probe, but it does not prove authenticated
production-kernel BIOS login, a BIOS installation medium or SATA boot.
The new runcom gate additionally requests a real disposable bootqa login,
UID, `uname -m`, exclusive creation, readback and cleanup of a file in its
RAM home using separate serial UARTs and local pipes; the password is not
retained in the logs. Host-only scanner/pipe controls pass. The actual
authenticated guest result requires its own CI evidence. The existing
EFI runcom gate is executed independently even if the BIOS runtime fails.

Both production-kernel prompt runs still report RS `srv_fork` ENOTSUP,
RTC fallback, missing devmand events, an `init.root` permission error and
utmpx accounting errors. Native BIOS ACPI root discovery/validation, safe
PCI/AHCI activation, full disk/MFS installation, release-media generation
and installed-disk boot remain separate blockers. Reuse the existing
NetBSD BIOS disk/MFS loader for the future actual media path. The BIOS
installer qualification gate has not been removed.

Qualify the new BIOS loader independently: boot the installation medium
in QEMU with SeaBIOS, install to a new empty virtual SATA disk, power off,
remove the installation medium, boot the installed disk to login, verify
the native machine and file persistence, and test shutdown/reboot. Repeat
for IPC payloads 56 and 120 and keep the existing UEFI and i386
regressions. Only then enable the AMD64 BIOS installer and publish a BIOS
bootable AMD64 release image. No successful BIOS boot from installation
media or the installed disk is claimed here.

### 31 December: development-media and compiler qualification

Runcom CI #70 passed both IPC profiles on `c7f3571f8869`: the development
UEFI USB and El Torito ISO reached the AMD64 RAM-root login prompt; the
separate direct SeaBIOS Multiboot transport authenticated the disposable
account and checked the native machine and RAM file readback. This is not
an installation to SATA, nor a BIOS boot from installation media.
Cross-toolchain CI #14 stopped at the old Clang aggregate-initializer
warning in `native_bios_map.c`. The explicit `.count = 0` initializer
retains C's zero-initialization of the remaining aggregate and changes no
map policy. This source is now an explicit candidate-workflow trigger.
The ordinary release readiness check remains unchanged pending real
installed-disk qualification.

CI #71 passed both runcom profiles. Cross-toolchain CI #15 proceeded past
the BIOS initializer and stopped on the same legacy Clang warning in two
EFI inventory test aggregates. Both named initializers and the matching
boot-memory fixture retain zero initialization of all fields. The fixtures
are explicit toolchain triggers; no production behavior or checks changed.

### 31 December: installer data transfer and verification tools

The synchronized AMD64 runcom CI #73 passed both profiles and the native
cross-toolchain CI #17 passed. The installer uses `dd`, `cmp` and
`stat -f %z` to copy, compare and verify the sizes of ordinary fixed-size
regions. Their original production sources and object lists are now
qualified as separate install-time ELF inputs, with `stat`'s existing
`readlink` link recipe. The MINIX tape header retains its established
command encoding in either include order; tape operations are not
qualified. The `dd` in-place byte-pair conversion does not call the
restrict-qualified `swab` with overlapping arguments. The ordinary
`stat` display prefix is copied only up to the available text, and the
numeric ID field is sized for the existing decimal format on both word
sizes. These changes do not activate any driver or install on a disk.
The separate installer staging and loader plan check remain mandatory,
and the login RAM-root profile and release readiness guard are unchanged.

### 31 December: checked PM/VFS shutdown transaction

PM now asks VFS to synchronize the mounted filesystems before stopping
INIT or killing any user processes. The prepare and commit replies carry
the requesting endpoint and the real VFS status; concurrent, mismatched
or interrupted requests cannot trigger the destructive phase. PM checks
the actual INIT stop result. VFS checks each subsequent sync and retries
busy parent mounts only while unmounting makes progress. A remaining
mount or filesystem error is returned to PM, not converted into a panic
or a successful reboot. RTC power-off is requested only after the final
successful VFS reply.

A failed prepare returns the error to the original caller. A failed
commit leaves the partially stopped system for diagnostics rather than
resetting it. Recovery after destructive shutdown and outstanding raw
block-device close errors still require qualification. The existing
native INIT stop and kernel abort admission, as well as ACPI S5, are
not relaxed by this change; native installed-disk reboot remains
unqualified. The host regression exercises actual PM/VFS control flow
with injected IPC and I/O results, not a physical or virtual reboot.
Both AMD64 IPC profiles and the i386 standard ABI compile the changed
PM/VFS translation units.

### RS publication and device-manager status

Ordinary service starts now defer the existing PM/VFS fork barrier until
the replacement endpoint has been published in DS. This preserves the
intended dead-driver recovery ordering without allowing the service to
run or map before the barrier succeeds. Unpublished replicas retain
their original synchronization point. Failed privilege assignment and
barrier calls return the original failure. RS distinguishes successful
DEVMAN transport from a successful bind/unbind, validates reply type and
native long status before conversion, and propagates cleanup errors
before acknowledging service-down. The targeted host test exercises
the real publication functions with controlled boundary results.

This does not admit native privileged forks, relax PCI/DMA/IRQ policy
or qualify a device-manager binding or driver restart in QEMU. The
native VM/PM/RS service creation transaction and SATA activation remain
separate prerequisites.

During rollback or ordinary service-down, DS, PCI and DEVMAN withdrawals
are independent: all are attempted and the first reportable error is
retained. A later PCI error must not replace an earlier DS error, and
an unsuccessful withdrawal must not produce the verbose success message.
The existing shutdown error policy is unchanged. The host fixture checks
all eight combinations of ordinary withdrawal outcomes and two shutdown
cases; it does not establish a native service creation or device runtime.

Native service-start acceptance remains separate from the legacy RS path:

- A refused start leaves the original service and unused process slots unchanged.
- A failed image replacement preserves the previous address-space ownership
  or completes verified teardown; it cannot report a successful start.
- The service must not become runnable before its image, registry and
  required existing service authorizations are consistent.
- A cleanup failure remains visible and must not be interpreted as proof
  of termination or permission to reuse resources.
- Qualification must cover the normal lifecycle and each failure phase,
  both AMD64 IPC profiles and the existing i386 ABI. Storage acceptance
  additionally requires real SATA I/O and an independently booted installation.

The current native VM fork refuses the sealed boot RS root. The current
RS image loader still uses the legacy VM clear/allocate/copy and PM exec
restart sequence, while VFS uses a native staged image transaction. The
refusal therefore remains in place. Successful host lifecycle checks do
not justify changing that policy or declaring the installer ready.

The optional installer set additionally builds the original `cp` and
`ln` sources under `/bin`. Their real in-tree metadata and symlink
providers are linked in the native userland; no host substitutes or device
access are used. Static link and stage evidence does not establish a
successful guest copy, symlink creation or disk installation.

Native AMD64 `cp` now sizes its ordinary buffered read by the static
userland buffer (`BUFSIZ` on AMD64 MINIX, existing size on other targets)
rather than relying on a kernel-only MAXPHYS definition. The real
`strncat`, `mkfifo`, `symlink`, `utimensat`, `utimens` and existing
MINIX `lchown` compatibility recipe are included by the installer
link qualification. Production NBMake object recipes for all ten tools
passed on ELF32/IPC56 and ELF64/IPC56 and IPC120. Both ELF64 profiles
linked all ten static executables with no strong undefined imports,
passed executable segment/constructor checks and host libexec preflight,
and separately staged twelve files (ten ELF, profile, inventory).
The ordinary 33-application RAM root excludes both new tools.
The installed-disk and release-readiness guards remain unchanged.

The next optional installation utility is the real `/bin/pax` with all
19 production sources (including the shared mtree/mknod sources and
actual in-tree library providers). Native compilation corrects inherited
ignored signal handling without aliasing old/new sigaction buffers, the
single native global definition, and the exact two-byte non-NUL ustar
version field. Actual NBMake object recipes for eleven tools pass ELF32
IPC56 and ELF64 IPC56/120; both ELF64 profiles link zero strong undefined
imports and eleven tools stage separately (13 files including profile
and inventory). Ordinary checked-out host nbpax tests read/extract a
local uncompressed and compressed archive (host gzip), compare bytes,
hard links and mode; separate symlink test avoids unsupported host
symlink metadata operations. The 33-application RAM root excludes pax.
Native guest pax and gzip, actual release extraction, SATA I/O and
installation/restart remain unqualified; release guards unchanged.

The full production compression manifests now also require the 69-member
liblzma archive from the in-tree XZ NBMake recipe, alongside zlib (15) and
bzip2 (7), in ELF32 and ELF64. The demand-linked ordinary XZ SHA256
client uses the real libc SHA2 and bswap64 providers; SHA2 finalization
array bounds now agree with the installed declarations without changing
the ABI. The exact residual allocator imports are `calloc`, `free`, and
`malloc`; omitting liblzma must leave the requested XZ entry points
unresolved. The explicit `--host-model` lane uses target headers and host
tools, with imported fallthrough warnings nonfatal only in that lane.
Local host ELF64 execution verified XZ SHA256 roundtrip and rejection of
truncated and damaged streams, without linking the host liblzma. Native
MINIX Clang/binutils qualification remains a separate required gate. This
is not an installed gzip executable or guest SATA installation.

The next optional installer binary is `/usr/bin/gzip`, with the complete
production `gzip.c` recipe and all three real compression archives. No
small-build, disabled decompressor, host compression library or substitute
stdio implementation is used. The production library recipes are data-model
qualified with the compact header profile (no IPC imports); gzip itself and
its libc use the selected IPC profile. The separate installer stage now
requires twelve ELF64 executables and fourteen files including profile and
inventory; the normal 33-application RAM root remains unchanged. This
stage does not qualify execution in the MINIX guest or installation to SATA.
Local production NBMake object compilation passed for ELF32/IPC56 and
ELF64/IPC56 and IPC120. Both ELF64 host-model static executables have
zero undefined symbols, pass the real libexec preflight (95 pages with
test stack, four load segments), and pass separate stage inventory and
reproducibility checks. The stripped gzip is 302688 bytes in this host
model for either profile; the ordinary RAM-root stage and negative
staging controls pass unchanged.

The authenticated qualification lane optionally adds a separate `/archiveqa`
fixture directory to the full RAM-root only, using the checked gzip and pax
installer-stage bytes and a fixed read-only script. The default 33-program
stage and twelve-tool installer inventory remain unchanged. The ordinary
bootqa account (UID 1001) creates a private directory in its RAM-backed
home, writes known text, creates a ustar archive, compresses, validates and
decodes it with gzip, extracts both the decoded archive and the gzip stream
through pax, checks the exact text and byte count and removes its files.
The host serial checker requires the exact archive completion line only
after the established native identity and RAM-file checks. Host pipe
regressions verify ordered results and suppression of the fixture password;
the local environment cannot create AF_UNIX sockets, so the existing
hosted socket test remains required.

Local real host-model MFS building, byte verification, substitution
controls and native memory/loader preflight pass on both profiles:
IPC56 8826880 bytes, 4877/5120 total pages; IPC120 8847360 bytes,
5003/5120 total pages. MEMORY payload plus its existing 64-page heap
is 2267 and 2283 pages, respectively, within the unchanged 2304-page
service limit. An earlier larger fixture exceeded that limit and was
reduced, not accommodated by increasing the budget. The actual archive
runtime result on the isolated native BIOS guest remains to be verified;
this is not evidence of installed SATA runtime, a release, or physical boot.

CI #82 built both bounded archive fixture roots and passed ordinary EFI
bootqa login in both profiles. The independent BIOS authentication/archive
check did not receive its final ordered archive result before its timeout;
no guest archive success is claimed. The raw post-password serial data
remains suppressed. The test now sends the original BIOS identity and RAM
check command unchanged, waits for its exact receipts and the next shell
prompt, then sends a separate short archive command. An ordered set of
whole-line, fixed archive milestones and an explicit failure receipt are
recorded without logging arbitrary guest text or credentials. Finishing
the test still requires every preceding milestone and the final exact
success marker. The read-only script remains within the same single MFS
block; memory limits and existing firmware/identity/rollback checks are
unchanged. The host pipe and scanner fixtures pass, including premature
marker rejection and the separate command sequence.

CI #83 obtained the ordinary BIOS login, UID/machine and RAM file/cleanup
receipts in both IPC profiles, then reached `ARCHIVEQA_HOME_OK` but failed
before `ARCHIVEQA_TAR_OK`. EFI login still passed. The next fixture checks
physical cwd and the known payload independently before invoking pax, uses
a private temporary directory, and emits only enumerated fixed failure
categories, never raw child output. A failure category prevents any later
success marker from being accepted; all earlier checks remain mandatory.
Review of the actual MINIX libc cwd traversal found a separate concrete
ordinary-buffer defect: shifting the path to the beginning of its caller's
buffer used `strcpy` on overlapping ranges. ASan detected the overlap on a
normal nested directory with only four spare bytes. `memmove` now preserves
that layout. The production traversal passed native host ordinary and UBSan
checks of exact, overlapping and large buffers, small-buffer failure and
cwd restoration; the full ASan/UBSan job remains required in CI (local leak
sanitizer cannot complete under the restricted executor). This is not yet
proof that the cwd defect was the guest pax failure; nor is it SATA proof.

CI #84 passed both actual host getcwd checks (including ASan/UBSan with
normal leak detection) and routine EFI/BIOS identity and RAM checks in
both profiles. The new fixed receipt `ARCHIVEQA_CAUSE_PAYLOAD` showed the
failure was before invoking pax, in formatted payload creation or readback.
It is not a confirmed pax defect. The fixture now constructs its exact
29-byte payload using the already qualified echo path, checks byte count
and shell read independently, and requires the complete native archive
round trip before the original exact printf/cat check in a separate
mandatory phase. This isolates those failures rather than accepting a
partial archive result or excusing a failed printf. All fixed receipts
including `ARCHIVEQA_PRINTF_OK` are required; the host pipe also refuses
success without it. Both production MFS/VM host preflights pass with the
same 4877/5003-page inventories and unchanged 5120-page limit; the script
still occupies one block. Actual guest execution and SATA remain pending.

Independent review of the production printf parser found another ordinary
builtin lifetime defect: the static result variable survives calls in the
same shell, including numeric-conversion errors and `\\c` stop-output.
The original actual parser, built with its persistent builtin entrypoint
on the host, fails a following valid call after an ordinary numeric error.
Reset the per-call result at entry. The isolated regression requires exact
output and status from numeric-error → valid string → stop-output → valid
string in one process. Ordinary and UBSan host runs pass; the full hosted
ASan/UBSan gate remains required. This is a confirmed shell correctness
repair, not yet proof that it explains the archive guest failure.
The same mandatory guest printf phase now also checks an ordinary invalid
numeric conversion, the exact four-byte stop-output result and the next
valid formatted file, without retaining its raw error output. Passing the
host parser does not replace this actual guest check.

CI #85 passed the existing normal login/RAM/getcwd gates, but both native
BIOS guests reached `ARCHIVEQA_CAUSE_PAYLOAD_CREATE`, before any pax call
and now even without formatted output. The underlying ordinary nested-file
creation failure therefore remains independent of the verified printf
parser defect. The new fixture first checks write access to its actual
current directory and ordinary descriptor save/restore, then splits relative
open from writing. If the relative open fails, it attempts separate absolute
ordinary and exclusive/no-clobber probes strictly for classification; none
can substitute for the required relative open and exact archive checks.
All failure receipts remain fixed and raw shell output suppressed. No
ownership, permission, descriptor, or kernel copy restrictions are relaxed.

The review also confirmed a separate VFS pathname defect on that ordinary
bare filename: `last_dir` compared a NULL separator pointer relationally
against its pathname buffer after handling the no-slash case. The actual
source fragment fails the host ASan invalid-pointer-pair check on `payload`.
Guard the trailing-slash loop explicitly when the separator is absent;
normal and UBSan tests pass for bare, relative, repeated slash, absolute,
root and over-length names. The hosted address/pointer-comparison/leak
sanitizer remains required (local leak finalization is unavailable). This
is a real defensive fix without changing access checks, not yet proof that
it caused the guest file creation failure.

CI #86's two IPC lanes passed the normal and hosted instrumented
getcwd, printf and VFS pathname regressions, and the actual guest progressed
past ordinary relative creation (`true > payload`) to the fixed
`ARCHIVEQA_CAUSE_PAYLOAD_WRITE`. Existing-file truncation and the subsequent
write must therefore be distinguished. Review independently confirmed two
VFS correctness defects: `common_open` discarded `truncate_vnode`'s error
on an existing regular file, and the existing failed-open cleanup did not
clear the descriptor's previously installed close-on-exec flag. The actual
source regression fails first on an injected ordinary filesystem error and,
with just the truncation fix applied, on the stale flag. Propagate the
existing error and clear the flag only on the existing non-suspended
rollback path, preserving permission checks, successful descriptors and
suspended calls. Ordinary and UBSan tests pass; full hosted instrumentation
is still required. The guest fixture now independently requires existing
empty-file truncation, append with exact length and overwrite with exact
readback. This is not yet a confirmed root cause of the guest write failure.

#### Bounded native boot pool after the retirement journal

CI148 (`4efb84f9`) measured 5029/5120 aggregate login-root pages in IPC56
and an actual 5152-page requirement in IPC120, where the 5120-page reservation
correctly rejected the twelve-image plan. IPC56 installer-only required 4968
pages and reached the unchanged file-mmap acceptance gate. The production
BIOS and EFI loaders now request a bounded 5376-page (21 MiB) payload pool,
1 MiB above the former 20 MiB reservation. The loader's independent
physical reservation, overlap and 16384-page maximum and the exact aggregate
and individual image preflights remain enforced. The new receipt structures
and exact IPC120 installation layout still require live qualification; the
larger real reservation is not a claim that the file mmap or SATA gate passed.
