# AMD64 native kernel link checkpoint (2026-12-28)

## Optional login root on #593 (28 December 2026)

Debian 13 GCC 14.2 and GNU ld 2.44 produced nine static MINIX ET_EXEC
files per profile (i386 IPC56, AMD64 IPC56 and IPC120). These are host
model checks. MINIX Clang, firmware boot and guest syscalls remain unverified.
The [new manifest](../../releasetools/x86-login-objects.manifest) covers
rcorder (2), login (3), sleep (1), sysenv (1), expr (1), stty (6) and
67 additional library objects including libc resolver and groups, libutil
login and sockaddr_snprintf, and libm floor. NBMake generates copyrightstr.c
and expr.c. Reuse the shell, libcrypt, CSU and compiler helpers below.
All six unpruned relocatable links require only the linker symbol _end.
The final checks cover entry, arrays, static imports, NX, W^X, IPC and
per-program providers. The loader checked all 18 installed AMD64 inputs.

| Twelve real images including 352 table pages | IPC56 | IPC120 |
|---|---:|---:|
| Original shell root (1605632 bytes) | 2765 | 2887 |
| Login root (2400256 bytes) | 2944 | 3065 |
| Remaining pages out of 3072 with login | 128 | 7 |

The opt-in build uses size optimization (-Oz), section collection and
omits asynchronous unwind tables for AMD64 C, limiting stack tracing.
Recheck every integrated image, especially after VM changes. Only 28 KiB
remain for IPC120. The 524288-byte default is unchanged. The fifth MFS
builder argument selects the login layout. Its 586 blocks include 16 free.
The checker walks the tree, validates modes, ownership and device numbers,
and compares file contents. The matrix writes session/manifest.cksum.

Use fresh paths and the NBMAKE and SDK setup below. Set HASHFILE to an
absolute private file with one fresh test-only bcrypt $2a$ verifier (cost
12–14, choose an input within the 32-character getpass limit). Keep the
file, images and memory ELF private. Identical inputs include the salt.
nbpwd_mkdb -L -p -V 1 builds both databases inside a temporary prefix.
All inherited passwords are locked. The test checks root and bootqa,
including bootqa name and UID keys and public password masking.

```sh
set -eu
umask 077
for p in 56 120; do
    X86_IPC_PAYLOAD=$p X86_VM_BOOT_EXPORT_DIR="$PWD/base-$p" \
      sh releasetools/test_amd64_vm_production_support_link.sh \
      "$NBMAKE" "/tmp/minix-sdk$p" --minc-partial-host
done
X86_LOGIN_ROOT=yes X86_LOGIN_HASH_FILE="$HASHFILE" \
  sh releasetools/test_x86_shell_matrix.sh "$NBMAKE" \
  /tmp/minix-sdk56 /tmp/minix-sdk120 base-56/mfs.elf base-120/mfs.elf session
for p in 56 120; do
    d="$PWD/session/amd64-$p"
    X86_IPC_PAYLOAD=$p X86_TTY_LINK=yes X86_LOGIN_HASH_FILE="$HASHFILE" \
      X86_QUALIFICATION_USERLAND="$d/install" X86_VM_BOOT_EXPORT_DIR="$PWD/login-$p" \
      sh releasetools/test_amd64_vm_production_support_link.sh \
      "$NBMAKE" "/tmp/minix-sdk$p" --minc-partial-host
    cmp "$d/imgrd.mfs" "login-$p/imgrd.mfs"
done
```

### Startup dependencies and gaps

1. INIT needs fork, controlling /dev/console and exec of sh /etc/rc autoboot.
   rc sources rc.subr and rc.conf with defaults and requires rc_configured.
   rc_real_work pipes to rc_postprocess with signals, waits, redirection
   and /var/run/rc.log. stty sets status, sleep runs in the background.
   Missing date supplies timestamps. Missing ps and sysctl have fallbacks
   to $$ and zero. rcorder -s nostart orders /etc/rc.d/*. Only minixrc
   is installed. BEFORE DISKS can warn about a missing provider.
2. load_rc_config and run_rc_command dispatch sh /etc/rc.minix start.
   Failure calls stop_boot. sysenv reads boot settings and expr handles
   options. Still needed for normal startup are minix-service and RS,
   readclock.drv and readclock or date, fsck -x /, mount -a with fstab,
   printroot, rm and devmand. Writable utmp and utmpx are mandatory.
   Unless skip_boot_config=1, RS edits rs/vm/pm/sched/vfs/ds/tty/memory/
   mib/pfs/init and the root service using mtab, cat, grep and cut.
3. Conditional gaps include rc.ramdisk for bootramdisk or umount and
   ramdisk for release, random and urandom, dd, wc and rc.cd for CD,
   mv for EFI fstab changes, is for debug keys, loadkeys for keymap,
   intr for single user and cp for /dev/ram. No full service installation.
4. ttys enables console and ttyc1–3. TTY and VFS must support controlling
   terminals, termios and /dev/tty. getty default uses gettytab and
   /usr/bin/login -p (04555 root). NSS files, group, shells, spwd.db,
   crypt, initgroups, setgid and setuid precede the bootqa shell (-sh,
   UID/GID 1001, home /home/bootqa mode 0700). Accounting uses /var/run
   and /var/log. Issue, MOTD and mail are optional.

### Pending QEMU checks

Use one CPU with -accel tcg -d exec,nochain -D qemu.exec. Run
`sh releasetools/check_amd64_login_qemu.sh "$d" "$trace" "$phase" qemu.exec`
on separate filtered observer prefixes for rc (15 events), console (20)
and login (33). The trusted observer must record completed operations
in the format of test_amd64_login_trace.sh, including rc ancestry through
subshells, globally ordered exec generations, successful exits, actual
read sizes and effective credentials. Supply a fresh six-digit console
challenge after login and require the shell to compute its value plus 17.
Never capture the password. The wrapper also requires ordered CPL3 block
addresses from the matching ELF files. Only parser fixtures ran. The
trusted observer, working fork/exec and live evidence are outstanding.

## Optional shell and root filesystem, 2026-12-28

Based on #587. Debian host GCC and GNU binutils linked real MINIX application
sources with staged headers. All three profiles produced static ET_EXEC
init, sh and getty without strong imports, INTERP or DYNAMIC. The host
checks cover CSU arrays, shell entry and segment permissions. The separate
MINIX Clang archive check still applies. No guest program ran here.

| Profile | sh with symbols | installed sh | MFS bytes | 10 services + 2 fixtures, pages / 3072 |
|---|---:|---:|---:|---:|
| AMD64 IPC56 | 705144 | 599448 | 1605632 | 2893 |
| AMD64 IPC120 | 705144 | 599448 | 1605632 | 3005 |
| i386 IPC56 | 901392 | — | — | — |

The 31 shell objects use all nine generated files. NBMake builds the host
tools including nbm4, nbyacc, nblex, nbperf and nbtic. The host link uses
the init compiler profile for libedit and sh, with size optimization for
AMD64 libraries after the initial import check and for getty and sh.
See [object manifest](../../releasetools/x86-shell-objects.manifest) for
both ABIs, including libl (2), libedit (25), terminfo (9) and the additional
52 libc objects. Each output includes the actual archive lists and sh.map.
The shell needs no curses or separate libsys symbols. MINIX wrappers use
the libc IPC implementation. The i386 archives contain compiler-rt helpers.
The inherited setpgid wrapper has only limited setsid semantics.

```sh
# NBMAKE and SDKs as in the header setup below. Use new output paths.
set -eu
for p in 56 120; do
    X86_IPC_PAYLOAD=$p X86_VM_BOOT_EXPORT_DIR="$PWD/base-$p" \
      sh releasetools/test_amd64_vm_production_support_link.sh \
      "$NBMAKE" "/tmp/minix-sdk$p" --minc-partial-host
done
sh releasetools/test_x86_shell_matrix.sh "$NBMAKE" \
  /tmp/minix-sdk56 /tmp/minix-sdk120 base-56/mfs.elf base-120/mfs.elf root-check
for p in 56 120; do
    d="$PWD/root-check/amd64-$p"
    X86_IPC_PAYLOAD=$p X86_QUALIFICATION_USERLAND="$d/install" \
      X86_VM_BOOT_EXPORT_DIR="$PWD/expanded-$p" \
      sh releasetools/test_amd64_vm_production_support_link.sh \
      "$NBMAKE" "/tmp/minix-sdk$p" --minc-partial-host
    sh releasetools/check_amd64_embedded_mfs.sh "expanded-$p/memory.elf" "$d/imgrd.mfs"
done
```

The default 524288-byte MFS remains available. The optional fourth builder
argument selects a staged install directory. Use matching MFS service
inputs for each ABI. The ELF files carry no independent IPC profile tag.
Install copies omit symbols. The test compares program headers and mapped
bytes excluding section-directory metadata. Keep unstripped files for PC
checks. The larger layout has 64 inodes, 4 KiB blocks, single indirection,
16 free blocks and a 16 MiB builder cap. The loader independently accepted
all six installed inputs with a test stack of 64 KiB. Recheck the page
budget with real TTY and INIT before firmware integration. These figures
do not qualify a twelve-service boot.

The root includes console devices, ttys, gettytab, rc, rc.subr, rc.conf,
defaults, rc.minix and rc.d/minixrc. Missing pieces include rcorder,
the full service scripts and utilities, login and account databases.
After fork and exec work, run
`sh releasetools/check_amd64_shell_trace.sh USERLAND_DIRECTORY OBSERVER_TRACE`.
A trusted host observer must supply a filtered trace beginning with
`QEMU amd64`, then sequence, PID, increasing exec generation, event and two
arguments. Record exec-commit only after successful image replacement
(path, parent PID), user-pc at executed instructions (lowercase hex without
prefix, CPL), and read-done/write-done at completed VFS returns (resolved
path, positive byte count). Select shell entry and main, an rc read followed
by parsecmd, then getty entry, main and console output and input.
The observer is pending. The parser unit tests use synthetic records only.
The checker cannot authenticate the producer or prove successful rc exit.

## Earlier kernel checkpoint

Base: draft PR #552, commit `8f207eca82846c97ab624d03c3cf0a0e96e8d09b`
(tree `c233142a6cd707c28b32189115fb5214dc83d22d`). This is a
native kernel build checkpoint, not a complete or installable MINIX release.

## What changed

* The normal kernel startup now executes memory validation, system call and
  IRQ-hook initialization, CPU accounting, PIT and FPU initialization before
  entering the ordinary native scheduler. Firmware instrumentation observes
  this path instead of substituting an alternative startup sequence.
* Native providers implement eager FXSAVE64 ownership, safe backtraces,
  early serial debugging, interrupt idle, raw TSC randomness, reset/halt,
  pinned root retirement and the existing public RO/NX information page.
  Physical VM memset validates the normalized free map and frame ownership
  before using a transient supervisor RW/NX scratch mapping; that alias is
  removed before returning. Common SYS_MEMSET now propagates its actual result.
* Native PM signal handling uses a 16-byte aligned context and SysV red-zone
  preservation; registers, selectors, RFLAGS, TLS addresses and MXCSR are
  checked before committing a return frame. The real libc trampoline replaces
  the missing __sigreturn import; PM only updates its signal mask on successful
  restoration. Host context tests exercise production handlers, with only
  simulated mapped user memory and CPU FPU mask. Native ptrace register write
  restrictions are present; syscall/single-step tracing and general fault
  delivery remain unqualified and are not enabled in the pinned dispatcher.
* The actual kernel NBMake graph now links all native production objects and
  existing support implementations, including kernel-ABI exec_elf and
  strlcat, through the high-half linker script. No CRT, userland archive,
  unresolved-symbol exception or section GC is used for the final link.
  The source-controlled full-release build.sh gate remains in place.

## Reproducible local checks

Using the repository root, an actual host NBMake and two fresh SDK directories:

```sh
root=$PWD
mkdir -p /tmp/minix-nb
(cd /tmp/minix-nb && sh "$root/tools/make/configure" && sh buildmake.sh)
NBMAKE=/tmp/minix-nb/nbmake
X86_HEADERS_EXPORT_DIR=/tmp/minix-sdk56 sh releasetools/test_x86_native_install_headers.sh "$NBMAKE" --host-check
X86_IPC_PAYLOAD=120 X86_HEADERS_EXPORT_DIR=/tmp/minix-sdk120 sh releasetools/test_x86_native_install_headers.sh "$NBMAKE" --host-check
for payload in 56 120; do
    sdk=/tmp/minix-sdk$payload
    NBMAKE="$NBMAKE" sh releasetools/test_amd64_kernel_core.sh "$sdk"
    AMD64_BMAKE_KERNEL_EXPORT_DIR=/tmp/minix-kernel$payload sh releasetools/test_amd64_kernel_bmake.sh "$NBMAKE" "$sdk"
    nm -u /tmp/minix-kernel$payload/kernel
    readelf -h -lW /tmp/minix-kernel$payload/kernel
    AMD64_TRANSFER_BUILD_ONLY=yes sh releasetools/amd64_transfer/test.sh "$sdk"
done
sh releasetools/test_x86_service_build_graph.sh "$NBMAKE" i386
```

Actual results, host GCC/binutils and staged MINIX headers:

| Gate | 56-byte payload | 120-byte payload |
|---|---|---|
| Core+kernel support before final linker | 2 linker boundaries | 2 linker boundaries |
| Complete high-half ELF64 ET_EXEC | 0 undefined | 0 undefined |
| Actual NBMake kernel graph, no test hooks | PASS | PASS |
| Scheduler, fork/exec metadata, signal/FPU host regressions | PASS | PASS |
| EFI test kernel + loader + VM build only | PASS | PASS |

The previous relocatable core had 29 post-support imports; now only
`usermapped_end` and `usermapped_nonglo_start` remain before the actual final
linker defines both. Both production ELF binaries have RX/R/RW PT_LOAD
segments, no interpreter/dynamic segment, and an isolated information page.
The measured file sizes were 161832 and 165928 bytes, respectively; exact size
and hash are compiler-dependent. The i386 production service graph and strict
ELF32 compile of proc, main, debug, clear, memset and trace passed. The AMD64
libc signal return C and assembly providers compile and relocate together.
The init stage-1/2 dependency test passed; stage 3 and getty's new final-link
expectations require actual NetBSD yacc/lex, unavailable on this host.

## Runtime boundary and next work

QEMU and OVMF are unavailable on the execution host. Do not equate any link
success with a guest boot. One targeted firmware CI branch can run the
existing 10 real service images with `AMD64_TRANSFER_SEF_CHECK=yes` to require
the actual VM SEF response and RS PM privilege/quantum checkpoint; TTY/INIT
are still qualification fixtures there, so that is not login evidence.
The production kernel link has no instrumentation.

Next: use serial logs to finish VM/RS production startup; admit and test
native TTY hardware IRQ and port/memory mapping paths; replace pinned-only
address-space ownership with full VM fault, fork/exec and release lifecycle;
complete native libc ucontext and the full init/getty/shell links; integrate
the EFI loader and real services into build.sh release/ISO/IMG; execute clean
SATA installation, reboot, login and shell, then full i386 regression.
ACPI poweroff, SMP and extended xstate are not claimed. A pinned service root
retirement quarantines its frames; general recycling is not yet available.
No master/stable change, no new Python build dependency.

### First targeted CI follow-up

Actions run 52297914246 stopped in its strict production BMake link: the
runner's GNU linker reported the imported AMD64 strncmp assembly had no
`.note.GNU-stack`. All eight imported string assembly providers now
declare their non-executable stack explicitly for MINIX, and the archive
test checks those metadata sections. Both production BMake builds and the
IPC56 core/context regression passed locally again. The strict linker
warning policy is unchanged.

The second targeted run [52298690013](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52298690013)
(job 161739836507) passed the strict production bmake link, built all ten
service candidates, passed the UEFI handoff at 512 MiB and 6144 MiB, and
reached the VM qualification fixture in CPL3 with advancing PIT time and
the real public kernel-information page. It then failed VM check 10:
nonblocking IPC to RS before its root is admitted is deliberately
rejected by the native boot admission check (ENOTSUP), but the old test
expected the common IPC result ENOTREADY. The amended test separately
checks ENOTSUP before root admission, EINVAL for ANY, and ENOTREADY
after admission before the RS request/reply exchange. No root checks
or production IPC checks have been disabled. The run did not reach
its real VM/RS SEF trial or a login prompt.

The previously failing native VM root integration host test now passes
with both SDKs:
```sh
sh releasetools/test_x86_native_kernel_vm_root.sh /tmp/minix-sdk56
X86_IPC_PAYLOAD=120 sh releasetools/test_x86_native_kernel_vm_root.sh /tmp/minix-sdk120
```
This includes public RO/NX alias protection, invalid mapping refusal,
VMCTL lifecycle and ELF32 SYS_FORK/VMCTL compilation. SMP is still
explicitly not qualified. The modified UEFI fixture compiles and links
with both SDKs; runtime requalification is required.


### Successful QEMU UEFI checkpoint

[Actions run 52299449375](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52299449375),
job 161742383282, commit `63ff9d7ac3b2fe029e3c27bd4d7a6cea98514a25`
(IPC56, Ubuntu 24.04, QEMU q35/TCG, OVMF, one virtual CPU): **PASS**.
The production NBMake kernel link passed. The independent firmware test
kernel passed the 512 MiB and 6144 MiB handoff, VM/RS fixture,
PIT/SYS_TIMES and twelve distinct root checks, and both intentional
invalid-image/missing-file rejection gates. In the ten-real-image trial
at 512 MiB, the actual VM and RS services ran in CPL3 and the kernel
verified the following serial markers:

```text
NATIVE: REAL RS ALL BOOT PRIVILEGES RETURNED
NATIVE: REAL RS PM QUANTUM VERIFIED
NATIVE: REAL RS PM PRIVILEGE RELEASE VERIFIED
NATIVE: REAL VM RS GRANT COPIED
NATIVE: REAL VM SEF INIT ASYNC ACCEPTED
NATIVE: REAL VM SEF RESPONSE AND RS PM RELEASE OK
```

The trial stops at this verified checkpoint; it does not prove PM/VFS
have completed SEF, TTY/INIT are production images, or that a user can
log in. IPC120 has local build and host regression evidence, not this
QEMU runtime result. Next changes should extend the real service
qualification past RS release, drive the native hardware IRQ/port I/O
and VM lifecycle work through production objects, and replace the
remaining two fixtures before login qualification. No full CI run or
release gate removal is justified by this checkpoint alone.

### Production initialization continuation

The initial VM root is already kernel-owned, not a writable VM-private
tree. VM's libc `brk()` now grows its actual heap with the existing
VM-only MAP_SELF/UNMAP_SELF interface, clears every new page, records its
physical owner, rolls back incomplete growth, and retires pages before
returning them to the allocator on shrink. This bootstrap heap is bounded
to 64 MiB, distinct from the existing 100 MiB slab mapping arena. The
kernel continues to reject conflicting mappings and non-free-map frames.
The i386 implementation is unchanged.

PM propagates failure to establish the user scheduler instead of
returning a successful SEF result. VFS validates the complete boot table
(slot, endpoint, PID, duplicates, count) and the synchronization send.
RS validates the responding service's slot, endpoint and initialization
state, and only consumes an outstanding boot initialization after a
successful acknowledgement (VM retains its asynchronous response).

Local host-linked production ELF64 service checks, including TTY, pass
with IPC56 and IPC120. The ten-service-plus-two-fixture loader plan needs
2578 and 2692 pages respectively, within the 3072-page reservation.
All changed common PM, RS, VFS and VM translation units also compile
using the staged native i386 headers. These are compiler/linker checks,
not actual i386 boot qualification.

The new opt-in `AMD64_TRANSFER_INIT_CHECK=yes` mode (requires SEF check
and all ten actual images) extends the previous firmware gate.
It observes the actual delivered PM→VFS messages, verifies every boot
slot and terminator, and requires delivery of VFS's OK reply to PM.
Rejected native calls in this trial print endpoint, operation and status.
The corresponding CI branch prefix is
`tests/amd64-efi-transfer-real-rs-pm-vfs-full-images-ten-sef-init-`.
The new marker must be obtained by execution, not assumed from the
build. This gate still uses TTY/INIT fixtures and stops before VFS goes
through its remaining SEF initialization; it is not a shell or installer
test.

Remaining blockers include the native boot service heap and anonymous
mappings with guarded thread stacks, wider root lifecycle and page fault
support, TTY hardware IRQ/port I/O, and production INIT/userland startup.
Do not enable the release target until the complete runtime and
installation tests succeed.

The separate host regression of the production VM heap controller passed
for both IPC configurations. Its host syscall adapter allocates actual
writable test pages and injects allocation/mapping failures; it checks
zeroing, preservation of existing data, rollback, shrink and reuse.
This is not a substitute for kernel/firmware execution.

```sh
sh releasetools/test_x86_native_vm_heap.sh /tmp/minix-sdk56
X86_IPC_PAYLOAD=120 sh releasetools/test_x86_native_vm_heap.sh /tmp/minix-sdk120
```

The extended firmware-test kernel also compiled and linked for both
configured payloads using `AMD64_TRANSFER_BUILD_ONLY=yes` with
`AMD64_TRANSFER_SEF_CHECK=yes AMD64_TRANSFER_INIT_CHECK=yes` and the ten
real ELF inputs. Local QEMU/OVMF are unavailable.

### Combined production initialization candidate

This continuation starts from PR #552 at
`886d150ab57b6fa14013c3d6d7d7fd154934573a`, preserving the new VM heap
controller, PM/RS/VFS initialization validation and production kernel
link. Firmware run [52303368834](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52303368834)
(#62) reached the real VM/RS SEF checkpoint but failed before the
PM/VFS boot table acknowledgement. The ten-image trial still used
a qualification TTY fixture; a separate earlier trial on the other
development line demonstrated why a real TTY image is necessary.

The previously tested serial-only EFI handoff, bounded VM own-root TLB
round-trip and native-width service panic diagnostic are now present on
this branch. The opt-in eleven-image initialization trial uses the actual
TTY ELF rather than the fixture, preserving the original SEF/PM/VFS gates.
The new script requires both initialization options for the actual TTY
trial. It does not enable unqualified native I/O, IRQ, cross-process memory,
or IPC operations. On failure it prints a bounded tail of the service
serial output.

Local actual production NBMake kernel links and the real VM heap test
pass for IPC56 and IPC120. The eleven real static service images build
in each profile; their boot loader plans use 2624 and 2746 of 3072 pages,
including the 352 service-table pages. EFI and the separate firmware
kernel with all eleven real images compile/link for both profiles.
The i386 production service and kernel dependency manifest gate passes.
These are not a successful runtime boot or installation. PM/VFS
synchronization, MEMORY initialization, TTY hardware and actual INIT
remain separately observable runtime milestones.

### Private bootstrap heaps for initial services

Firmware CI [#63](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52306941703)
verified the real PM/VFS table acknowledgement. It also exposed a
specific remaining error: the native VM constructed pinned service
address spaces from their ELF images, without the legacy VM region
records used by ordinary `brk()`. MFS therefore could not allocate its
initial buffer arrays.

The native inactive image loader now records the exact end of the last
writable ELF load segment and eagerly allocates a private 256 KiB
RW/NX bootstrap reserve for initial system services. All pages are
zeroed, validated and detached from the temporary alias before ordinary
boot-root admission. Allocation failure rolls back the incomplete
image. VM records the reserve only after image construction and permits
logical break changes within it only for the corresponding admitted
sealed boot root. This is intentionally bounded; it retains the pages
until root teardown and does not implement a general active-root
allocator, demand paging, or general mmap. The initial VM retains its
separate dynamic bootstrap heap; i386 is unchanged.

Both IPC payloads passed actual host loader tests, including the new
heap page permissions, zeroing, undersized capacity and rollback.
Both production kernels, eleven service links and EFI test builds
passed. The new opt-in boot heap scenario retains the PM/VFS gate
and additionally requires the real MFS VM_BRK reply, MFS fresh SEF
response and actual RS acknowledgement. Its runtime result is still
required. MEMORY, TTY hardware and full process lifetime remain
separate prerequisites, and complete login or install is not claimed.

### Serialized own IPC reset during boot

Firmware CI [#64](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52310305354)
verified the actual MFS allocation and completed SEF response and RS
acknowledgement alongside PM/VFS. MEMORY still failed the common
own-IPC reset used by chardriver startup. The old bootstrap dispatcher
did not have the lifetime of the registered async tables needed by the
common cancellation routine.

The bounded native adapter now preflights the live privilege records
and all known pending, registered async tables for an admitted system
service's reset of its own IPC references. It retains only those
validated table records during the serialized common handler and clears
the temporary scope immediately afterward. Common call masks, per-entry
cancel semantics and the existing owned-root copy checks remain
authoritative. No arbitrary peer copy or generic state-control request
is enabled. Both native kernel links and the extended firmware test
build pass for both IPC payloads. Runtime proof must include MEMORY's
actual reset return, its fresh initialization response and RS
acknowledgement, while preserving the previous PM/VFS/MFS checkpoints.
TTY's hardware and general VM/IPC lifecycle remain unqualified.

### Root file system qualification

Firmware CI #72 (the candidate containing PR #575) admitted all twelve
actual boot images, ran the real native INIT and verified its UID 0 and
PID 1 replies. The earlier real TTY interrupt and MEMORY state-table
checks also passed. This is not a login or installation test.

The extended CI #73 (PR #576) uses a deterministic qualification MFS
ramdisk with a verified console character device. Its runtime gate
requires the actual root READSUPER transaction, the returned directory
inode, MFS lookup of the console device, and a successful VFS access
reply to INIT. CI #73 stopped before mounting: VFS's anonymous mmap
requests returned success for lazy regions, and a subsequent real brk
was refused by the fixed bootstrap heap limit.

The native VFS candidate now uses actual eagerly backed private
anonymous regions and a separate bounded heap extension. The kernel
validates each update against the exact admitted, inactive VFS root
while VFS waits for its VM reply; the existing VM allocator owns the
payload frames. Map guards remain reserved and unmapped. Removal
detaches mappings before returning frames. Read-only permission checks
verify the real active root. These operations are deliberately limited
to the initial VFS service until general process root lifetime,
demand paging and fork/exec are qualified. The new QEMU root gate must
pass before claiming a mounted root filesystem.

CI #74 stopped in the host root-link fixture before the guest test.
CI #75 (PR #578) reached the twelve real boot images and the prior
INIT identity checkpoint, but MFS and DS reported failed anonymous
mmap calls from their actual libc allocator. The next candidate uses
the same independently bounded private anonymous and heap-extension
mechanism for the initial VFS, DS, MFS and PFS slots. Each has its own
root and heap accounting; no newly allocated private frame is shared.
The existing MFS block allocator's MAP_ANON|MAP_PREALLOC request is
also supported. Only VFS may replace an existing stack prefix with an
unmapped guard. The qualification now requires actual MFS and DS
mapping events as well as the original root READSUPER and INIT console
access checks. General service replacement, fork/exec, demand paging,
physical-disk installation and login remain unqualified.

CI #76 (PR #579) verified actual MFS and DS anonymous allocations,
MFS initialization, VFS's nine worker threads and the guarded stack
mapping, then delivered VFS's actual root READSUPER to MFS. RS entered
its normal main loop and requested GET_MACHINE, which the narrower
bootstrap dispatcher did not admit. The next candidate admits that
existing read-only common kernel request for the admitted root system
service, bounds its real output and compares the transferred machine
structure with kernel state. The root qualification requires successful
real VFS brk and guard replies; the independent heap-extension marker
is emitted only if ordinary startup actually grows beyond the original
reserve. The root READSUPER reply and console access are still mandatory.

**Verified milestone, 2026-12-28:** native firmware
[CI #77](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52337913834)
passed on commit `73062f4eb80d02d030684677ed074eb6259692ae`.
The 512 MiB QEMU UEFI AMD64 run used the 56-byte IPC payload and all
twelve real boot images. VFS delivered root READSUPER to MFS and the
real MFS response succeeded. INIT (PID 1, UID 0) requested access to
/dev/console, MFS verified the character-device lookup, and VFS
returned success. RS machine data, DS/MFS anonymous mappings and
VFS's actual guard and brk replies were independently confirmed.
This qualifies the RAM-disk MFS root and console path lookup, not a
complete native operating-system release, a physical disk install,
a console open/read/write transaction, subsequent fork/exec, or login.
The 120-byte experimental IPC payload (128-byte total message) also
passed the same native QEMU root qualification in
[CI #78](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52339189006)
on commit `efc657b6447db733c4d63616eb2a50d0d2128354`. Both profiles
therefore have actual root MFS and console-path evidence.

The optional post-root trial (`AMD64_TRANSFER_INIT_POSTROOT_CHECK=yes`,
with root qualification enabled) continues real INIT rather than
stopping at ACCESS. It matches actual PM replies for every initial
signal registration and SIG_SETMASK, and VFS replies for closing
file descriptors 0, 1 and 2 (OK or EBADF, as INIT closes even unopened
descriptors). The old root, service and interrupt assertions still apply.
This next trial does not substitute for console open/read/write,
fork/exec/wait, a complete installed filesystem or the login milestone;
its guest result must be verified separately.

CI #79 delivered all root MFS and console lookup milestones, the initial
signal mask, and VFS close replies for descriptors 0–2. The real PM
signal-action requests returned ENOTSUP from the boot virtual-copy
provider; this left the post-root qualification incomplete. The next
candidate permits only the input designated by INIT's actual delivered
signal-action request while INIT is awaiting PM's reply. The ordinary
kernel-call permissions remain in effect. The scope is consumed or
cleared with the request; this is not support for general process copies,
signal delivery/return, or full process creation. Both production kernel
and firmware links still pass for both IPC profiles; guest qualification
is pending.

[CI #80](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52345012326)
passed the actual post-root INIT trial on commit
`f7967661d526916de95ee815768556fcd8c9ebca` (56-byte payload). All twelve
initial signal registrations, the mask and standard descriptor closures
were observed in the real service replies. The wide profile remains
built and linked but not yet runtime-qualified for this additional stage.

The opt-in `AMD64_TRANSFER_INIT_FORK_CHECK=yes` trial continues through the
first ordinary INIT fork. It requires the actual PM and VM request,
matching new kernel endpoint, VFS's fork reply, correct parent PID and
child zero replies, and the child's subsequent ordinary IPC. A request
alone cannot satisfy the gate. This is not yet a qualified process
creation implementation, shell exec, or login. The old post-root and
root-only test modes remain unchanged.

CI #81 reverified the complete post-root signal and descriptor stage,
then stopped before the first fork after the real MIB service's
SYS_VIRCOPY calls returned ENOTSUP. The next candidate admits only
INIT's actual startup sysctl buffers for the two node creations and
securelevel read. The service's normal MIB permission checks and the
kernel-call mask remain authoritative. The existing bounded copy path
checks both mappings and consumes the input scope; an initial root-path
string may be read only from the same requestor and within its declared
size. The reply clears this scope; generic peer copies remain unavailable.
The fork trial now also checks the actual replies for these three sysctl
requests. No fork or login has yet passed.

CI #82 reverified the post-root stage but MIB returned EPERM. The normal
MIB credential check calls PM synchronously before copying the requested
node. The previous request scope was incorrectly cleared by the nested
reply. The next candidate retains the same INIT request only across the
matching credential reply for PID 1 and effective UID 0; a different or
failed reply clears it. It also enrolls MIB's real dynamic-node allocator
in the existing bounded private boot-service arena; the allocator retains
its independent frame ownership and mapping checks. No generic peer
access, security-level override or successful fork is claimed.

CI #83 still failed at MIB; CI #84's test-only transaction trace verified
that the real credential reply retained the input/output scope and the
96-byte input copy succeeded. The reply scope was then lost before the
actual 96-byte output. The next candidate preserves the request across
MIB's own matching nested VM allocation replies, and handles bounded
read-only inline startup queries using only the actual caller's declared
output buffer. MIB's own node and authorization semantics remain in
force. The test trace contains only operation identifiers, scope flags,
lengths and statuses, not addresses or data. No fork execution is claimed.

CI #85 verified both real INIT sysctl node creations and securelevel
read, and delivered its first real fork request from PM to VM. The
ordinary common fork path then asserted because the native initial
process had an admitted page-table root but no conventional VM region
records. It did not create a child.

The next candidate records the actual INIT image's sorted user leaves
in VM's region AVL, grouping contiguous equal-permission pages while
retaining individual physical references. The existing boot payload
owner remains responsible for frames; metadata rollback cannot free
those frames. The pinned records preserve writable and executable
permissions separately, do not allow common COW or page faults, and
are checked against every live kernel mapping before INIT starts.
Until dynamic root admission and frame lifetime are implemented, a
fork of the sealed root returns ENOTSUP before changing either slot;
it is not falsely reported as successful. The isolated regions trial
requires the real inventory, all previous MIB/root checks and the
actual VM/PM refusal; the existing full child-execution test remains
strict and independent. This is a prerequisite, not a native fork.

### Integrated twelve-image userland qualification

The shell candidate #590 is combined with #591 (the VM INIT region
inventory candidate qualified by firmware CI #86). The actual host-model
applications link in i386 IPC56, AMD64 IPC56 and IPC120 with no strong
imports; the staged shell is 599448 bytes. Both expanded MFS images are
1605632 bytes, and the original 524288-byte image still passes. The real
MEMORY ELF is checked against its own generated MFS, not a ramdisk built
with a different MFS executable. The actual loader plan with TTY and INIT
instead of the two fixtures uses 2765/3072 pages in IPC56 and 2887/3072
in IPC120, including 352 service-table pages. No reserve increase.

The explicit firmware test branch suffix `fork-regions-shell-*` builds
and validates userland before the real MEMORY link, and retains the
prior root, MIB and INIT-region gates. Observer parser fixtures also
reject a failed symbol reader. The test does not claim successful
fork, exec, shell execution, rc completion, getty I/O or login; each
needs real guest evidence. i386 stable/master is unchanged.

Firmware CI #87 reached the real final shell link on Ubuntu with GNU ld
warnings about executable-stack assembly notes and then failed the strict
segment gate. Explicit `-z noexecstack` is now applied to init, sh and getty
static links. Every final binary must have exactly one RW/NX GNU_STACK,
no WX LOAD, and no dynamic interpreter/segment. The local GNU ld 2.44
rebuild was byte-identical to the previous nine application binaries
(three programs in three profiles); both staged AMD64 sets are identical.
An inert link-only NX fixture passes and executable-stack metadata fails.
No runtime proof is implied by these linker checks.

### Detached first-fork clone trial

CI #88 confirmed the expanded real MFS, 158 INIT pages in five regions,
root console access, signals and MIB, with the first real fork delivered
and explicitly refused before any child slot was changed. The next
candidate tests an independently allocated inactive root for that exact
request. The existing VM allocation and virtual copy interfaces are used
only for the quiescent INIT parent during the matching PM/VM transaction;
the kernel checks the active VM-owned writable destination and the common
kernel-call mask. Each child frame must be distinct from every parent or
previous child frame; the temporary writable alias is retired before the
leaf is mapped with its original permissions. Failure releases only owned
inactive pages after unmapping; the parent is unchanged. The trial
validates and releases the detached root before returning ENOTSUP: it does
not yet admit or schedule a child. The original real-child runtime gate
is retained separately, and the explicit clone trial must report exactly
the inventory page count from the real VM. This is not a general peer-copy
permission or a relaxation of ordinary authorization.

The local real twelve-image plans including the expanded root and detached
clone code are 2771/3072 (IPC56) and 2893/3072 (IPC120). The hypothetical
wide eleven-service plan with the unused large fixture is 3073 pages; that
fixture is not loaded in this twelve-image test. The applicable real
loader plan remains a hard gate, with no reserve increase and no change
to the original fixture configurations' checks. Both local firmware and
production kernel/service links pass; guest clone proof remains pending.

CI #89 reached the actual VM clone/release diagnostic for all 158 INIT
pages, then the explicit fork refusal as expected. The job was red
because the trace matcher treated two equal inventory reports as a
malformed number. The checker now requires the initial report, the real
fork request, the second identical inventory, one matching clone/release
and the subsequent explicit refusal, in that order. The actual CI trace
and nine rejected parser-only mutations pass locally; these are not
evidence of a running child. No production code is changed by this fix.

### Integrated login qualification on the verified clone candidate

The separate userland PR #596 is integrated with #595 (CI #90). The
local Debian 13 GCC 14.2 / GNU ld 2.44 build independently linked all
27 applications, nine in each of i386 IPC56, AMD64 IPC56 and IPC120.
All final images retain the explicit RW/NX stack and strict ELF checks.
Both expanded MFS images are 2400256 bytes and their private account
databases and filesystem contents passed; the old 524288-byte image
remains valid. No verifier or account-bearing image is committed.

The actual twelve-service login image plan, including the detached-clone
VM code, requires 2950 pages (IPC56) and 3071 (IPC120). One page of
headroom is not a robust budget across compiler versions. The bounded
AMD64 firmware reservation is increased from 3072 to 3584 pages (12 to
14 MiB), leaving 634 and 513 pages respectively; the actual loader plan
still has to fit. This does not change i386. The explicit `shell-clone-login-*`
firmware test branch builds the expanded image with a freshly generated
private test verifier, validates the ELF and MFS, and retains the actual
root, MIB and detached clone gates. It does not exercise login or retain
a known test password, and no account-bearing artifact is uploaded.

### Optional expanded startup userland

The native shell reached its actual CPL3 entry in CI #99/#100, and
the real runcom descriptor open/dup/close in #104/#105. Ordinary
MFS read into the shell buffer is not yet qualified. To prepare the
next startup stage without changing the existing boot budget, a separate
opt-in builds the actual NetBSD-derived `date`, `cat`, `mkdir`, `rm`,
`mv`, `chmod`, `hostname` and `sync` using the real source Makefiles
and MINIX libc providers, including the inherited lchmod compatibility
implementation. It does not claim that their system calls work at
runtime. No core-service privileges or kernel call masks are changed.

Set `X86_STARTUP_UTILITIES=yes` together with `X86_LOGIN_ROOT=yes`
and the existing `X86_INIT_GETTY=yes X86_INIT_SHELL=yes` qualification
settings when invoking `test_x86_init_link_prefix.sh`. With the same
two root options, run `stage_amd64_shell_root.sh` on its export directory;
the expanded ramdisk builder requires the existing fifth private
test-verifier input. The original options and 3-/9-application layouts
remain unchanged. Do not pass an account-bearing image or private verifier
to public artifacts.

Each of the eight separate applications has a reviewed object inventory
(9 real application objects, 23 additional real libc/compat objects)
and a static ELF64 link with no unresolved imports, exact entry point,
constructor/destructor checks and RW/NX stack. Both IPC56 and IPC120
profiles pass. The eight stripped images occupy 1,028,656 bytes (255
4-KiB data blocks) in either profile. The expanded MFS stores 17 real
applications and verifies exact file contents, modes, inode/zone maps,
the device nodes and the free-space reserve. It is an opt-in host-built
qualification root, not a release image. Its additional memory consumption,
the process service lifecycle and ordinary execution remain to be verified
before any firmware/guest qualification. `ps` still needs the actual
process-info/libkvm path. This change does not remove the native release gate.

Both deterministic expanded MFS images are 3,461,120 bytes, and all
eight file-substitution controls reject mismatched contents per profile.
The previous 2,387,968-byte login image and 524,288-byte minimal image
still pass. The actual twelve-image MEMORY embedding and boot-loader
plan also pass with 3,266/3,584 pages (IPC56) and 3,386/3,584
(IPC120), including 352 service-table pages. This is a preflight
reservation calculation, not measured runtime memory headroom or boot.

The corresponding actual firmware test kernel links for both profiles
with the expanded root; it is not executed in this host-only step.

### ACPI static service link (2026-12-30)

The existing storage qualification now also links the actual 151 ACPICA
production translation units into a static ELF64 ACPI service using the
ordered MINIX service libraries and real CSU. The gate checks ELF class,
executable type, absence of strong undefined imports and dynamic loader,
and non-writable executable load segments. It consumes only the combined
object freshly produced by the existing native ACPICA object-inventory
check; it does not install or execute the ACPI service. PCI and AHCI
checks are retained. The complete storage gate runs in the existing
AMD64 runcom workflow. ACPI firmware access, interrupts, resource
authorization, SATA transfers, installer media and installed-disk boot
remain separate runtime qualification requirements.

[Runcom CI #50](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52755538645)
stopped before guest execution in the fortified GCC build of the actual
ACPICA table lookup. The six-byte OEM ID and eight-byte OEM table ID are
fixed-width byte fields, not C strings. Their normalization now copies up
to the field width and zero-pads shorter inputs, retaining the existing
lookup comparisons, signature handling and table validation. The host-model
object gate explicitly enables fortification; a native test exercises 18
ordinary identifier and field-width combinations, without touching firmware.
No compiler warning, validation, or service permission is disabled.

### AHCI ordinary storage requests

The existing AHCI driver now uses the available physical descriptor capacity
of its existing authorized mapping call, reserves space for both sector pads,
and validates the exact requested byte total and original alignment and
32-bit DMA aperture before submission. A contiguous or fragmented ordinary
buffer is accepted only when the mapping is complete; incomplete mappings
still fail. Opening absent or out-of-device partitions fails before the open
count or worker count is changed. The final close reports an actual supported
cache-flush failure and retains the existing shutdown check; devices without
flush capability retain their prior close behavior. These checks do not change
PCI/VM authorization, device activation or ownership. Native object and inert
host fixtures qualify the source in both IPC profiles, not actual SATA I/O.

### Dedicated SATA data/flush qualification

The test-only source `releasetools/amd64_ahci_data_probe.c` supplies two
isolation-separated modes. A host binary creates a **new**, exclusive
16 MiB regular scratch image with a run-specific 32-hex-character nonce.
The host also verifies every byte after the guest stops. The MINIX binary
rejects paths other than whole primary-controller disk nodes, requires a
block device, exact zero-base capacity and the complete expected scratch
contents before writing. It writes two bounded sectors, requests the
existing `DIOCFLUSH` ioctl, reads back every byte, and checks close status.
No host device or real installation disk is used. The runtime marker and
independent host comparison are both necessary; an object, static link or
host fixture test is not runtime proof.

The qualification-only binary is compiled and exported with
`X86_AHCI_DATA_PROBE=yes` alongside native startup applications. It is
deliberately excluded from the ordinary RAM-root stage. Do not execute it
until the existing authorized PCI/ACPI/AHCI resource and VM/DMA/IRQ
lifecycle is operational in a disposable guest. Next require the real
AHCI-backed filesystem root and actual installed SATA reboot. The native
release qualification guard remains in effect; no driver permissions are
broadened to make this test pass.

### Storage resource admission and teardown

Before admitting storage services to the native AMD64 boot, the legacy
ACPI-wide physical-memory grant is explicitly refused on AMD64. This is
a fail-closed qualification state, not a replacement firmware resource
authority. The legacy i386 behaviour is unchanged. Normal ACPI table and
device-resource handling still needs a validated firmware inventory and
independently enforced ownership; do not activate the storage probe by
granting broad access.

AHCI independently checks the configured SATA/AHCI PCI class after
reservation and checks the BAR alignment. It enforces DMA buffer alignment
in release builds in addition to the unchanged 32-bit aperture. Because registering the existing IRQ policy may itself unmask the line,
both registration and enable follow reset, confirmed hardware masking,
and preparation and activation of all port resources. Teardown must successfully
withdraw the IRQ policy before freeing buffers or unmapping registers; an
unconfirmed withdrawal leaves the backing allocated. These are conservative
checks of existing interfaces, not proof of DMA isolation or successful
device activation. The inert fixture and actual object builds are separate
from the future real device qualification.
