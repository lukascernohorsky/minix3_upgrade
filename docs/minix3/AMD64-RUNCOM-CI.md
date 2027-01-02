# Native AMD64 runcom qualification

[Česky](AMD64-RUNCOM-CI.cs.md)

The isolated `amd64-runcom` operation builds a fresh SDK, native kernel and
MINIX services and runs the startup trial under QEMU/OVMF. It is not a full
release, installation, or interactive login certification.

Run locally on a supported build host with C and linker tools, m4, QEMU,
OVMF 4 MiB firmware, and the system crypt development library. FreeBSD
requires 15.2-RELEASE or later. Choose an external output directory:

```sh
sh build.sh -m amd64 -a x86_64 -O /tmp/minix-runcom-56 -V MINIX_IPC_PAYLOAD=56 amd64-runcom
sh build.sh -m amd64 -a x86_64 -O /tmp/minix-runcom-120 -V MINIX_IPC_PAYLOAD=120 amd64-runcom
```

The two profiles use separate build roots. The dedicated GitHub Actions
workflow runs both profiles on Ubuntu 24.04 with fail-fast disabled, only
on explicit `tests/amd64-runcom-*` branches or manual dispatch. The existing
i386 release workflow is unchanged. The ordinary startup trial must finish
without ignoring errors; the existing unqualified full-release gate stays
in place. A passing runcom trial is not yet a full login or installation.

## Completion checkpoint

The default `files` phase proves the real shell reads rc files and reaps
its immediate pipeline children. Child reaping alone does not establish
that the startup script completed successfully.

Set `AMD64_RUNCOM_PHASE=completion` before invoking the same isolated
build target. In GitHub Actions, a ref named
`tests/amd64-runcom-completion-*` selects this phase for both profiles.
It additionally requires two distinct subsequent user processes to enter
their independently admitted executable images in user mode, the real
runcom child to release its address space and the original INIT wait for
that exact child to report a normal
exit with status zero. An unrelated child, failed wait, stopped child or
nonzero exit cannot produce the completion marker. The host observer test
does not replace this runtime evidence.

The early native lifecycle now retains the predecessor of an executable
per process rather than for the whole system. Each admitted child can
replace its initial image independently and normal process exit releases
both its images. The one in-flight staging transaction remains serialized;
the same process cannot replace an already replaced image until general
reclamation is implemented. No permission, endpoint, receipt or mapping
validation is removed. This is a startup milestone, not general exec
qualification.

The initial static user stack is now 128 KiB, independent of the existing
64 KiB argument-frame limit. Ordinary timezone formatting in the imported
libc needs more than 64 KiB of stack. The loader still copies only the
validated frame, zeroes the rest, keeps the guard unmapped and rolls back
failed allocations. The same native loader regression runs before the
QEMU startup trial for both IPC profiles.

PM rotates the child process slot, so a table reservation tied forever
to a former slot would exhaust the finite boot reservation even after
ordinary successful child exits. The kernel now returns validated,
detached and zeroed dynamic table reservations to a bounded pool.
Selection is non-consuming until successful publication; rejected
admission leaves the reservation available. Static boot roots and live
or quarantined predecessors are never pooled. The completion trial
requires evidence of actual reuse following normal process cleanup.

The expanded AMD64 qualification root includes the actual NetBSD-derived
`ps` formatting and option processing with a native live-only backend.
It uses the existing authorized KERN_PROC2, KERN_LWP and KERN_PROC_ARGS
MIB calls, retains real numeric library providers, and explicitly refuses
kernel memory and dump-file options in this profile. It does not expose
a raw memory reader or bypass the MIB server. The host-model fixture
exercises ordinary process records, parent PID, bounded argument data,
retry and existing permission-denial propagation. The larger real
root has a bounded 16 MiB boot reservation and a matched VM/kernel
service manifest limit (previously 1280 pages); the older MFS layouts are
still independently checked. Actual guest execution remains a CI gate.

A successful completion phase is still not an interactive login or an
installable system. The subsequent milestones are INIT reading
`/etc/ttys`, starting real getty, and interactive console login.

When a real checkpoint is missing, the test also prints bounded ordinary
text from the two guest service serial logs already captured by QEMU.
Missing, empty or linked files are not treated as diagnostic evidence.
This adds no guest access or network connection and does not change the
success criterion.

The expanded qualification image also includes the existing NetBSD
`/etc/rc.d/DISKS` dependency marker referenced by `minixrc`.
The actual host-built `rcorder` is run against the exact staged pair
in both input orders: it must emit minixrc before DISKS without a
diagnostic. No guest startup script is executed on the host. The MFS
checker verifies the new inode, mode and bytes, and rejects substitution
of the dependency file. Legacy image profiles retain their inventories.
The missing provider warning alone does not explain the earlier guest
rcorder failure (the host command returned zero despite the warning).
Native MIB, terminal and subsequent startup operations still require
actual guest evidence; no permission checks have been relaxed.

The expanded RAM-root image stages the actual MINIX `/bin/printroot`
with its existing filesystem-version and libc providers, including the
fortified copy and diagnostic functions. Its root-only block node
`/dev/imgrd` is major 1, minor 6, the device already mounted by VFS
for this RAM image. This is not a guessed physical SATA device. The
host-model test executes the original `printroot -r` algorithm against
an ordinary controlled directory/device inventory (matching block,
wrong type, absent match and lookup failures), refusing any filesystem
probe; it does not operate on a real device or claim guest execution.
MFS verification checks the exact new block mode, owner and device
number and rejects a corrupted minor. Earlier image profiles remain
independent. Completion now also requires real subsequent rcorder and
printroot CPL3 gates; those show execution, not successful root identity
or an installable system. MIB and terminal failures remain separate.

The qualification harness reports the first occurrence of each internal
diagnostic signature and counts at powers of two. The bounded table has
an explicit overflow count. This prevents a repeated failing call from
obscuring earlier events or making the job log too large to retrieve.
The same observer records ordinary subsequent exec request delivery,
VFS forwarding and result, and VM stage/commit/abort requests by endpoint,
using no path, user data or addresses. Existing acceptance gates are
unchanged; the trace is not a new success criterion and makes no
authorization or production-kernel behavior changes. A host test
exercises repeated/distinct signatures, overflow and saturation.


## Startup ordering status

A nonzero exit from the real `rcorder` command now aborts the startup
script with the same status, even if rcorder printed a partial list.
The existing metadata pipe forwards that status to INIT; no startup
script from the partial list executes. The explicit test override remains
available after successful ordering only. The local shell regression
exercises direct glob expansion in two directories (no extra subshell),
empty-list rejection, PATH lookup, ordering output,
missing command, error/partial output, and the metadata exit path.
The expanded RAM-disk builder additionally uses the real host-built
rcorder with the staged MINIX startup scripts and the same shell function.
This does not establish that the AMD64 guest can run rcorder; QEMU
completion still requires the existing native CPL3 and INIT wait gates.


When the startup list is empty, the real shell reports the number of
directories recognized and nonliteral matches. The qualification-only
observer separately samples ordinary VFS stat/fstat/lstat/open/getdents
requests and matching replies by full endpoint. No filesystem paths,
addresses or data are recorded; unrelated requests and endpoint reuse
cannot match an earlier request. Sampling has its own bounded table and
does not affect permissions, transfers or completion gates.


## Ordinary directory enumeration

The native directory-read operation is tracked as its own VFS/MFS
transaction, with the original caller's exact buffer and length.
Its record transfers use the common grant verifier and the existing
endpoint, waiting-caller, direction, grant and range checks. It does
not admit unrelated operations or modify the kernel permissions.
The completion test additionally requires a successful actual
GETDENTS reply; the previous real rcorder/printroot/INIT gates remain.
An unsupported 32-bit file-system offset is rejected before VFS
allocates the directory grant, preserving normal cleanup.

## Serialized native exec requests

The VM native image staging operation is currently a single transaction.
Independent shell children can request exec concurrently. PM now keeps a
bounded FIFO of ordinary AMD64 requests until the previous VFS/VM/PM
transaction completes. A queued process retains the normal VFS-wait
signal behavior. The boot observer preserves each pending request by
its full endpoint; another request cannot replace the active transaction.
Only an exact matching PM forwarding can begin an idle transaction.
Failure and genuine SYS_EXEC completion release the active state.
No change is made to grant, copy, endpoint, process privilege or
admission checks. The host regression exercises actual PM submission
with a mocked VFS transport and confirms ordered forwarding, unchanged
arguments, deferred requests and the original response path.
The i386 path still forwards directly.


## Ordinary pipe fstat

After successful directory enumeration and rcorder exec, the process
also needs the normal stat metadata for its pipe descriptor. PFS
already implements the stat operation. The native transaction now
supports its existing fixed-size result only for the corresponding
ordinary fstat, with the original buffer, size and common endpoint,
direction, grant and range verification intact. The completion gate
also requires an actual successful pipe stat for rcorder.
The host VFS test exercises the PFS stat wrapper and its normal
retry/revoke path, not guest execution.

## Completion of concurrent process exits and boot-parameter lookup

A real runcom can finish one child while a different executable image
is still being staged. PM defers only the final exit step after VFS and
event subscribers complete, retains the process-table entry after the
parent collects status, and drains completed exits before it forwards
the next queued native exec. Normal scheduler stop, SYS_CLEAR, VM_EXIT
and all kernel ownership checks are unchanged. The production PM host
fixture exercises this ordering and unchanged exec arguments in both
IPC profiles; guest completion is a separate gate.

The startup script distinguishes an absent boot parameter (sysenv
status 2) from an actual lookup failure. A failed request cannot select
the old ramdisk unmount path. The normal stop action does not need startup
parameters. An installed local startup hook's failure is propagated.
These checks do not replace the ordinary PM boot-parameter API or
synthesize success. Full runcom, console and interactive login remain
runtime qualification milestones.

## Additional startup utilities

The expanded qualification image also includes the actual NetBSD-derived
`/usr/bin/cut` and `/usr/bin/wc`, and the ordinary MINIX `/bin/ramdisk`.
The native static build includes the real wide-character I/O library
providers. MINIX wc uses the standard stream buffer size for both byte
and wide-character buffers rather than relying on a kernel physical
I/O size macro unavailable in the AMD64 user ABI. Counting semantics,
including multibyte state across reads, are retained.

The existing memory driver's MIOCRAMSIZE request transfers a 32-bit byte
count on either architecture. The utility checks the complete decimal
kilobyte input and conversion range before opening the device, uses an
explicit 32-bit argument, and reports close failures. An actual wc host stream fixture checks ASCII counts and
UTF-8 split at the read boundary (a UTF-8 host locale is required). A host test
executes only the ordinary size parser, never an ioctl or device access.

The expanded image has 26 static executables. Staging and loader tests
cover every one, and the independent MFS checker validates their exact
directory placement, mode and bytes, including independent substitution
checks. Older MFS fixture layouts remain accepted only with their exact
legacy inventories. These host checks do not prove execution of the
utilities in the guest or successful startup/login.

Local host qualification of this expanded inventory built all 26
executables for each IPC profile, the twelve real boot images, and the
firmware test link. The deterministic MFS was 4,698,112 bytes (IPC56)
and 4,702,208 bytes (IPC120); the exact twelve-image loader plans used
3,613 and 3,739 pages of the existing 4,096-page reserve, respectively.
The 512 KiB fixture and previous expanded layout also passed the
independent checker. These sizes may vary with the supported linker.
No authorization or memory reserve changes were made.

## Named boot parameters and ordinary terminal startup operations

The earlier CI stopped at the normal PM delay-stop operation and reported
errors from sysenv and stty. The native startup dispatcher now records a
blocking, genuinely delivered named PMGETPARAM request from the admitted
ordinary user endpoint. It permits only the exact original descriptor,
its bounded key, then the bounded result at that caller's designated
buffer. Each phase follows a successful common copy with the normal
kernel call mask, endpoint and mapped-range validation unchanged.
The actual PM handler and lookup remain authoritative, including absence
and too-small-buffer errors. The unrelated legacy bulk and parameter-set
operations are not enabled by this startup scope.

The existing common PM RUNCTL operation can delay-stop ordinary admitted
users blocked on a PM or VFS call. A resume is admitted only after the
common handler actually stopped that full endpoint, and the record is
consumed on resume or clear. Other running/sending or system processes
are not admitted by this subset. The common handler's actual error
status is preserved; no fake successful stop or resume is generated.

Ordinary terminal attribute and line-discipline queries/sets use the
same exact VFS-to-TTY magic-grant verification as read/write. Only the
explicit terminal data requests supported by the real driver are
qualified here, with the original user request, matching CDEV ioctl
and exact grant direction, byte count and caller buffer. Hardware
control and unrelated ioctls are excluded. The common driver and grant
checks remain authoritative. The scope is consumed on successful copy.

The completion trial requires actual sysenv named-value and stty
line-discipline copy markers, in addition to the earlier runcom and
INIT gates. The host checks exercise actual PM lookup and common
RUNCTL, the actual VFS grant constructor, and bounded request fixtures
on both IPC profiles; they never execute a guest or control a real host
process/device. Ordinary ps process information, general signal and
terminal behavior, interactive login and installation still require
actual native results. No permissions are added to the kernel call mask.

## Larger MEMORY image and rc lifecycle

The Ubuntu IPC120 job of CI #17 built a 4,755,456-byte MFS, 13 pages
larger than the locally qualified IPC120 image. It then stopped in the
MEMORY loader preflight with the old 1280-page per-service limit: the
service requires its actual ELF/stack plus 64 heap pages. The separate
kernel and VM manifest capacity is now a matched 1536 pages; the
existing address, permission and aggregate 4096-page reservation checks
are unchanged. The real loader accepts a benign 1266 ELF/stack-page
fixture plus 64 heap pages, and rejects 1554 plus 64 with an explicit
capacity diagnostic. This is not a guest executable or relaxed check.

The actual IPC56 run of CI #17 reached the multiuser-startup messages and
confirmed the sysenv and stty markers and ordinary PM stop calls. It did
not reach INIT's successful runcom wait. When ps cannot identify the
subshell, the optional rc metadata flusher is no longer launched with
the top-level PID as a fallback. The mandatory MINIX rc bridge returns
and propagates its actual status rather than signaling the assumed
parent. Optional rc.d errors still have their ordinary logging. The
root device is checked before any cleanup: an active or unknown
/dev/imgrd is never detached or freed, and an unsuccessful unmount
is never followed by a resize. A failed fsck or mount is not reported
as successful multiuser startup. These host-model tests perform no
real device operations or process signals.

The missing actual service/FS and hotplug programs in the qualification
root, supported clock operations, process information and successful
authenticated login remain further prerequisites. No test success
criterion is removed.

### Native filesystem startup tools

CI #18 booted both IPC56 and IPC120 through the real runcom checks;
the corrected service capacity admitted the larger Linux-built root.
The required MINIX startup bridge correctly returned an error at the
missing fsck rather than continuing to a misleading multiuser message.

The expanded qualification image now includes actual MINIX mount,
umount, readclock, minix-service, the imported fsck wrapper and fsck_mfs
from their production source files. Their real libc/libutil providers,
including the spawn interfaces, are linked and checked with no strong
unresolved symbols. The fsck wrapper shares one ckfinish definition
under -fno-common; fsck_mfs preserves the signed 32-bit on-disk maximum
file size and uses portable inode, offset and size diagnostic formats.
The statvfs and fstatvfs public aliases now resolve to real definitions.
The affected filesystem objects compile on ELF32 and both ELF64 profiles.

Both complete local host-model links, 32-application staging, actual
loader preflights and negative staging controls passed. The root image
contains the qualification-specific fstab and mtab for the actual
mounted /dev/imgrd; it does not claim that a SATA filesystem was installed.
All application and mount-record replacements are rejected by the MFS
checker. The deterministic expanded images are 5,419,008 and 5,427,200
bytes, and the twelve-service plans require 3,794 and 3,921 of the
unchanged 4,096 reserved pages. The original smaller images remain
available.

Guest execution of the new tools, real service configuration and device
startup, supported clock operations, process enumeration and interactive
login are still pending. This does not certify full boot or installation.

### Native wall-clock and explicit runcom completion

CI #19 entered the multiuser startup path with real fsck and mount in
both profiles. The final INIT wait still reported status 1. The observed
clock error was the native kernel-call admission not yet supporting the
ordinary PM time requests. The existing common SYS_STIME/SYS_SETTIME
providers are now reached only by the actual PM service through the
unchanged common kernel-call privilege mask; PM's existing SUPER_USER
check remains. The common time handler checks signed adjustment bounds,
nanoseconds, the actual unsigned clock_t tick range and full HZ ratio,
and returns errors without wrapping or truncating. Native QEMU completion
must observe a successful common PM time update and the resulting clock
state, not merely a successful build.

The rc worker now emits its exact final status explicitly before normal
exit and retains an abnormal-exit trap. A failed metadata write remains
an error. The root service name is parsed from the actual mounted-root
record without an external grep dependency; duplicate, malformed and
missing root records are rejected. Local lifecycle and clock models touch
no real clock, process or device. Both actual ELF64 kernels link, and
affected ELF32 objects compile. Device manager startup, system service
configuration, process enumeration and actual login are still pending.

### Mandatory startup order

Before invoking any rc.d script, the common rc worker requires exactly one
MINIX startup bridge (minixrc). An absent or repeated bridge aborts the
startup sequence rather than treating an incomplete order as success.
Normal optional-script failures retain their existing handling. The
local lifecycle tests use inert script recorders to check empty, missing,
duplicate and valid orders on sh and bash; they do not start a system.

### Service and clock startup status

Native completion CI #20 on 98a0c103 reached ordinary service startup
in both IPC profiles, then stopped at a rejected RS configuration
operation. The diagnostic information service /service/is was absent
and the RTC service could not initialize; the guest used the existing
fallback date. Neither profile qualified for completed runcom.

Normal boot now leaves diagnostic function-key dumps off unless
debug_fkeys=1 is explicitly supplied. Zero or an absent parameter
does not start that optional service; other values are rejected and
explicitly requested diagnostics must actually start. The qualification
image still does not contain a native information server.

Required RS configuration checks now stop on the first failure and
preserve its service name and exit status; the root-service edit is
also checked. This does not change kernel authorization. Clock startup
retains the native RTC, firmware and fixed-date fallback order, but
reports failure if even the last setter fails. The actual helpers
are covered by 26 inert local cases, not a guest qualification.

### RTC calendar read reliability

The shared PC RTC driver checks every register read immediately and
never retries an I/O failure as an unstable sample. The caller's
calendar is updated only after two matching snapshots and validated
BCD digits, hours, month length and leap-year day. This retains the
existing year pivot, Y2K mode and timeout. The native runcom host
preflight runs the actual decoder and acquisition code against inert
register fixtures: 936 invalid BCD cases, 16 individual read failures,
calendar validation, timeout and resampling. No real RTC I/O or
RS policy change is involved; live RTC startup remains to be verified.

### RS executable image reads

The ordinary RS executable reader now obtains the size from the opened
regular file, checks its representability in the native size type, and
reads the entire image using ssize_t results. Interrupted reads retry;
short reads accumulate and premature EOF, size changes and I/O errors
discard the private buffer without publishing a partial image. The
existing service authorization, scheduling, and execution checks are
unchanged. Inert local fixtures cover successful short reads,
interruptions, and 13 distinct error/cleanup cases. The RS manager
object also compiles against the actual ELF32 and ELF64 public
headers for IPC56/120. This corrects an ordinary service-image
prerequisite, not the rejected running-service privilege update seen
in CI #20; native service launch still requires guest verification.

### RS service configuration validation

Creation and editing use the same common scalar request validation.
For an existing service the check runs after authorization and before
the scheduler stops it. The request bounds cover the actual metadata
arrays, string sizes, signed priority, quantum and CPU count. CPU
selection retains the ordinary BSP fallback for an unavailable CPU,
with a valid machine topology required. Existing kernel authorization
and later configuration checks are unchanged. The inert host model
checks 42 ordinary parameter cases and the source ordering of the
authorization, validation and scheduler operations. Actual RS request
objects compile for ELF32 and ELF64 (IPC56 and IPC120). This does
not yet qualify the kernel-side running-service update.

### Atomic kernel privilege validation

The common kernel handler now validates all active access-table counts
before an existing privilege structure can change. A fresh service
request validates the same bounds before a privilege slot is allocated.
The ordinary dispatch and caller authorization remain unchanged. The
host test models the exact validator and updater with inert structures:
six refused configurations leave the entire original synthetic target
unchanged; a valid ordinary update and a reduction in entries succeed.
It also checks validation precedes fresh-service allocation. Actual
kernel objects compile for ELF32 and ELF64 (IPC56 and IPC120).

The CI #20 rejection occurred in the AMD64 bootstrap admission path,
before the common update could execute. This atomicity prerequisite
does not by itself support the full running-service operation. Native
runtime service management must retain the existing kernel authorization
and complete the real service lifecycle; no rejection is treated as
successful boot.

### Restricted native update of an existing boot service

The native initial service path can now pass a tightly scoped, ordinary
RS edit to the common kernel handler when the existing service's
effective access is retained or reduced. It is bound to the delivered
synchronous edit, a successful current privilege read of the same
existing target, and a one-use immutable checked input. No new kernel
calls, IPC peer access, identity, signal-manager assignment or effective
hardware access may be granted by this path. The ordinary kernel-call
permission checks and common update validator remain authoritative.
Unsupported or increasing-policy requests still fail closed.

The host preflight tests the pure monotonicity predicate with 13 inert
records, not live permissions. The QEMU checkpoint requires a successful
real common update and verifies the effective installed policy; it is
not an unconditional success marker. This is a conservative stage of
the native service management port, not general runtime privilege
management or complete dynamic service creation.

### Qualification-only RS refusal reasons

CI #21 on 5c401590 verified both native kernel links and the pure
restriction predicate. Both QEMU profiles still stopped at the ordinary
RS edit with EPERM before the completion checkpoint. The optional
information-server error is absent; clock startup still used the
established fallback.

The qualification dispatcher now reports a fixed reason category for an
RS edit rejection, including transaction/snapshot, target/input,
policy category, or refusal by the common handler. The categories expose
no target data, pointers, permission masks or access tables. The policy
predicate returns the same acceptance decision, and all refused
operations keep the same error. Production kernel linkage contains no
new test observer. The 13 host cases additionally check eight classified
refusals. These diagnostics are intended only to determine the missing
production-lifecycle prerequisite in the isolated QEMU run.

### Equivalent primary signal manager representation

CI #22 on 687331dd classified the refusal in both profiles as the
initialization/signal configuration comparison. The boot configuration
assigns RS the root service's actual endpoint, while the shipped
service configuration names the same manager as SELF. MINIX's
cause_sig() resolves SELF to the target's full endpoint. To keep even
the raw installed kernel configuration unchanged, the native edit now
preserves the current primary manager representation when the two
values name precisely that same existing target. Neither a different
endpoint, a backup manager nor initialization flags are normalized.
All other request, identity, common authorization and decreasing-policy
checks remain unchanged. The pure host fixture adds five cases to the
13 existing ones, including the full-endpoint distinction. This is a
candidate for the observed failure, not a confirmed guest result.

### Native RS to VM call-mask transport

The native VM configuration request carries the two current 32-bit mask
words inline in a versioned 56-byte record. This avoids transferring a
remote pointer or enabling an additional cross-process memory-copy path.
Both native IPC envelopes use the same record; the i386 protocol is
unchanged. The sender is explicitly RS, and existing VM ACL dispatch,
endpoint validation and kernel privilege checks remain in force. A missing
mask is distinct from a present zero mask. The host regression links the
actual producer and receiver to an inert record-only transport and builds
both architectures from the staged SDK. This is not a successful boot:
QEMU still needs to demonstrate service configuration and startup.

### Existing service scheduling during native boot

The shipped service configuration changes initial boot priority/quantum.
For a kernel-scheduled existing service, a native edit may send its exact
validated scheduling tuple only after the actual common restrictive
privilege update succeeds for that same service. This does not change the
kernel-call permission mask, scheduler identity, CPU affinity or any
memory/copy permissions. The bootstrap path is bounded to the configured
normal service queue range (not the kernel task queue), at most 500 ms,
and the current CPU. The normal scheduler performs the operation. The
first-start path and unqualified scheduler transitions remain unchanged.
The host checks do not prove complete multiuser boot.

### Prepare ordinary RS input before changing a service

RS stages all existing configuration strings in local bounded buffers,
using the same checked transfers, after the existing call authorization
and before stopping an existing service. A failed transfer leaves the
live slot and scheduler untouched. New service initialization uses the
same staging helper. The local regression covers every staged transfer
failure, complete input, and invalid metadata; it never runs a service.
No native kernel access policy or copy authority changes. CI #27 reached
successful RS configuration and then refused a copy during VM
configuration; this staging change is not yet a demonstrated remedy for
that refusal or a successful guest boot.

The subsequent current privilege read is also staged in a local record:
failed reads (including a partially written destination) and a refused
scheduler stop leave the stored RS record unchanged. Only a successful
read and stop publish that snapshot to the existing edit path. The
ordinary common kernel checks are not changed. The actual `do_edit`
control-flow regression checks eight pre-edit failure positions and
consecutive independent service records using inert local functions.
This does not make later kernel/VM updates transactional and does not
establish native boot success.

### Repeated service configuration: classify copy refusal

CI #28 tested the staged-input and local-snapshot fixes together.
Both actual guest profiles completed RS configuration and stopped
while configuring VM with SYS_VIRCOPY returning EPERM. The staging
fixes do not yet resolve that result. The next qualification run
reports a fixed, bounded reason category for each existing early
copy refusal, including missing requester context, invalid input size,
and descriptor versus staged-field mismatch. Admission conditions,
short-circuit order, return values and checked ranges are unchanged.
Only the qualification build reports the category; no addresses,
payload contents or access rights are printed. The production kernel
does not contain these test hooks. This is diagnostic evidence, not
a change in permission or a completed boot.

### Native service-name lookup without a peer-memory copy

CI #29 classified the EPERM in both actual profiles as the requester
context check. The shipped RS entry names its signal manager as SELF;
VM names its manager as rs, which the ordinary service configuration
parser resolves using minix_rs_lookup before sending RS_EDIT. The
legacy lookup transfers a pointer and name length and is not an edit
transaction. The native lookup now carries a bounded NUL-terminated
service label directly in the existing reserved message bytes, marked
with version 1. This removes the need to copy peer memory for a name,
without changing the common RS lookup or kernel authorization.
Both 56- and 120-byte profiles retain their message sizes, existing
field offsets and the ordinary lookup opcode; i386 keeps its original
protocol. The native receiver rejects malformed versions, pointer
fields, lengths and inconsistent termination without a remote-copy
fallback. The common active-service name lookup and ESRCH semantics
are retained. The producer's local errors use positive libc errno.

The regression executes the actual producer and receiver using an
inert local label table and no live IPC. It covers sequential labels,
maximum/invalid lengths and rejected malformed fields in both native
envelopes. The actual ELF32/ELF64 objects and full architecture gate
passed. This is a candidate correction for the observed failure:
the next actual QEMU run must establish whether VM configuration
and subsequent service startup now progress.

### Establish the fixed VM supervisor at the end of native bootstrap

CI #30 reached the real VM edit in both profiles without the preceding
SYS_VIRCOPY refusal. The next failure was the restrictive privilege
update's signal/initialization category. The original boot kernel gives
VM a SELF signal manager while RS is being started. The ordinary
shipped VM configuration selects the root RS supervisor. The native
bootstrap now establishes that fixed supervisor only after delivery of
the actual initial static VM's successful SEF init message to RS and
the successful normal GET_MACHINE reply to the initialized static RS
(main requests this after SEF startup). Full endpoints, static privilege
IDs, existing role flags and admitted roots must still match. Only
the initial SELF representation is replaced, once, by the statically
defined SRV_SM; no user-supplied manager is accepted and no other
field, kernel-call or IPC policy is changed. The ordinary edit
restriction predicate remains byte-for-byte unchanged.

The actual lifecycle regression uses inert local records and covers
early, failed and repeated init, invalid identity/readiness, changed
manager, and the one-time fixed transition. Both real production
kernels and the full architecture contract pass. The qualification
build records the completion category; the next QEMU run must
demonstrate successful VM and subsequent service configuration.

### Native SCHED handoff and completed runcom (2026-12-30)

Base: PR #677, `e3ea2121d0a76254906f50417ecc3710b032ce81` (CI #31).
The native dispatcher formerly admitted SCHEDCTL/SCHEDULE for ordinary
users only. A successful restrictive RS_EDIT now arms a one-time proof
of that exact service's real RS -> SCHED SCHEDULING_START IPC. The
common handlers retain authority over assignment and scheduling; the
qualification checks the actual scheduler pointer, priority, quantum,
and runnable quantum state, not just OK replies. Subsequent scheduling
is scoped to the existing owner. The existing kernel-scheduled service
path and configuration remain unchanged. INIT's existing shared user
privilege is restricted without acquiring system-process privilege.

The root MFS edit subsequently exposed two missing operations in RS's
normal read_exec path: bounded read-only VFS/MFS transfers tied to the
real blocked requester, and private eager anonymous pages in RS's
existing sealed root. These use the existing checked VFS grant and VM
region/backing-page machinery; no cross-process allocation, RWX,
fixed mapping or write-file authority is added.

Local validation on Linux x86_64, QEMU 10.0.13 TCG / OVMF, separate
IPC56 and IPC120 SDKs and outputs:

- `sh releasetools/test_x86_build_target.sh`: PASS, including i386 IPC
  consumer compilation and both new host regressions.
- Both profiles: real ELF64 kernel and service link checks PASS.
- Initial `AMD64_RUNCOM_PHASE=completion sh build.sh -m amd64 -a x86_64
  -O <external-output> -V MINIX_IPC_PAYLOAD=<56|120> amd64-runcom`
  reached MIB, PFS and INIT configuration, then failed at root MFS's
  image allocation. After the above RS allocator correction, both
  staged SDKs were refreshed with the changed com.h; the same kernel,
  production service build, embedded MFS validation and real transfer
  test were rerun with the completion flags. Both returned 0.
- Both actual OVMF guests reported exactly three
  `NATIVE: RS EDIT CHECK: userspace service scheduling verified`
  markers, `NATIVE: REAL RS ACTIVE ANON PAGE MAPPED`,
  `NATIVE: REAL INIT RUNCOM WAIT STATUS 0x00000000`,
  `NATIVE: REAL INIT RUNCOM EXIT ZERO`, and
  `NATIVE: REAL SHELL RUNCOM FILES OK`. The completion gate now also
  requires the scheduler and allocator evidence.

This is a runcom qualification, not an installed or fully qualified
production system. The existing RTC driver startup still returns
ENOTSUP from srv_fork (the existing fallback date is used); one live
console also reported `/var/run/devmand.pid: Not supported` even though
the asynchronous startup script returned zero. Next: continue past the
runcom gate, qualify getty/login and fix the dynamic RS service lifecycle
(fork, privilege setup, transactional exec and cleanup), including RTC
and devmand. Then qualify the full release media and SATA install/reboot.
No authentication, BIOS boot, release ISO/IMG or disk restart has been
demonstrated by this test.

### Post-runcom qualification: MFS writes, INIT signals and getty

[CI #32](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52674405987)
passed both IPC jobs for commit `7d8b7e8450378d6f2b7fa10120c0172c35854ac5`.
That gate deliberately stopped the qualification kernel only after the
real INIT runcom child exited with status zero. To observe the next
real startup steps without modifying /etc/rc, a separate local
continuation was run in both IPC profiles.

1. The original boot reached multiuser startup, but MFS returned
   ENOTSUP for ordinary file-write safecopy and PM was refused when
   it requested a delayed signal stop of the static INIT (endpoint 11).
2. MFS now admits a magic CPF_READ grant only for its actual VFS
   REQ_WRITE, the matching ordinary user's blocked VFS_WRITE and the
   original bounded buffer/direction. RS remains read-only. The common
   grant verifier and the final pinned root/range checks still apply.
   Both real continuation guests no longer reported the devmand PID
   file failure and progressed to its scripts and missing /sys/events.
3. PM's existing delayed-stop/recorded-resume logic now includes only
   the exact static INIT with its original user privilege and PM signal
   manager, not other boot services or INIT's non-signal exit stop.
   The firmware qualification kernel also links and maps the existing
   native SYS_SIGSEND, SYS_SIGRETURN, SYS_GETMCONTEXT and
   SYS_SETMCONTEXT implementations, just as the production kernel does.
   Both real guests proved a successful INIT delayed stop and resume.
   They then reached another INIT fork, but INIT raised SIGABRT.
4. An independent getty gate captured the actual INIT stack candidates
   and ELF symbols: the PC was in _ipc_sendrec_intr, with abort,
   wrterror/wrtwarning, malloc_init and pubrealloc on the bounded stack
   scan. Disassembly of malloc_init identified the failed initial page
   directory mmap path. INIT needs private anonymous pages before it
   can maintain login session state. The fix admits INIT's exact sealed
   root in the existing ordinary-user RW/NX arena; VM merges all new
   anonymous region pages with the pinned construction inventory for
   fork, and the kernel independently checks the live parent pages.

5. With that fix both IPC56 and IPC120 reached the same genuine
   `REAL INIT RUNCOM EXIT ZERO` and `REAL INIT ACTIVE ANON PAGE MAPPED`
   checkpoints; there was no subsequent allocator SIGABRT. Both then
   faulted in the initial INIT user stack: vector 14, error 6, address
   `0x6ffec8dc`, at `0x4221fa` (IPC56) / `0x422260` (IPC120).
   The actual ELF disassembly identifies libc tzload, which reserves
   `0x11a68` bytes before local variable writes. This exceeds the
   existing 64 KiB initial stack. The INIT-only initial stack reserve
   is now 256 KiB; the bounded, eagerly mapped RW/NX stack and existing
   guard check are retained. The actual ELF preflight uses the same
   constant, so the additional pages are included in the budget.

The opt-in next gate is now
`AMD64_RUNCOM_PHASE=getty sh build.sh -m amd64 -a x86_64 -O <external-output> -V MINIX_IPC_PAYLOAD=<56|120> amd64-runcom`.
Unlike completion it must observe the actual ELF64 getty entry in a
new admitted process root, entry into CPL3, and a real serial login
prompt, in addition to the complete runcom proof. It must fail if any
of these are missing. It does not authenticate a user: the disposable
qualification root contains a random verifier without a retained
password. Authentication and interactive shell verification require a
separate live console test with an ephemeral private credential.

With the 256 KiB stack, both local OVMF/QEMU TCG guests reached real
ELF64 getty CPL3 (four entries each) and emitted `Minix/amd64
(Amnesiac) (console)` followed by `login:` on tty1. This is actual
interactive-console startup, not authentication. INIT no longer
faulted in tzload. The serial prompt is immediately followed on the
same line by INIT's asynchronous utmpx error; the initial end-of-line
predicate missed it. The corrected predicate requires the actual
runcom and getty markers plus a line-start console prompt (including an
optional host name), and passed when evaluated against both captured
live serial streams. Its host regression includes interleaved diagnostic
text and rejection of a diagnostic merely mentioning login. Both IPC
profiles passed the architecture regression script, including i386
consumer compiles; the separate core/kernel tests passed, with actual
native ELF64 kernel link and zero unresolved imports. The larger real
login root boot preflight used 4523/5120 and 4649/5120 pages for IPC56
and IPC120 respectively. A fresh complete getty gate and actual live
password authentication remain follow-up qualification; accounting
records currently fail (utmpx EINVAL), and `init.root` is denied.

Remaining production work includes the RS/PM/VM dynamic service
fork/privilege/exec/cleanup transaction (RTC still fails at srv_fork),
the native VFS shebang path (the existing ELF-only native stage rejects
/etc/devmand/scripts/block), and the real devman event filesystem
(/sys/events). The asynchronous hotplug startup's zero shell status
does not qualify those components. The full release-readiness gate
`sh build.sh -m amd64 -a x86_64 target-check` still correctly returns
1 (also lists memory.h and ipcconst.h). The strict non-bootstrap VM
ELF64 final-link diagnostics in both profiles still fail on pt_ptmap
(native VM live-update root/table ownership); the explicit boot-only
link is not a full production VM. No toolchain or release media
is built by that command. Do not remove the gate, mark the bootstrap
image as a release, or promote either IPC profile without end-to-end
installation and disk boot tests.

### Firmware resource inventory (private AMD64 handoff v2)

The existing final UEFI memory map now retains typed ACPI reclaim and NVS
intervals in a bounded, sorted private inventory alongside the conventional
memory inventory. The loader already checks the full descriptor map. The
inventory and native allocator independently check interval bounds, page
alignment, ordering, type and separation from conventional RAM and boot
ownership; the data is not mapped, reclaimed, exposed to services or used to
grant privileges. Old handoff versions are rejected by the existing version
and size check. The production loader/consumer fixture verifies both types
and the unchanged VM allocation, and the independent metadata fixture
checks sorting, a 64-bit address and clearing stale entries. This is a
prerequisite, not a qualified firmware table walker, ACPI activation, DMA
isolation or permission to run the SATA probe.

The firmware diagnostics report PRESENT or EMPTY without exposing addresses;
QEMU qualification requires exactly one such marker per successful transfer.

### EFI ACPI root preflight

The native EFI application selects the unique standard ACPI 2.0
configuration entry (or the legacy ACPI entry when no 2.0 entry exists).
While EFI's own mapping remains active, it verifies the RSDP signature
and checksums, then the selected XSDT/RSDT directory signature, bounded
length, entry width and checksum. Each entire read must be within one
independently validated readable EFI ACPI reclaim/NVS interval. Other
memory is neither read nor mapped; no addresses or authority are
published to a driver. The root directory entries are not followed.
Ordinary host fixtures use owned arrays for both XSDT and RSDT and verify
the absent and unreadable inventory cases. Successful transfer in the
QEMU qualification requires the actual firmware root verification marker.
The RAM boot itself remains independent of ACPI availability; ACPI service
activation, child-table validation, DMA ownership and the actual SATA
probe remain separate gates.

### EFI ACPI child catalog preflight

After the root-only stage above, the private EFI preflight checks the
direct children of the verified XSDT/RSDT, before ExitBootServices and
without creating any mapping or permission. At most 256 entries,
1 MiB per table and 4 MiB of total child bytes are accepted. Each
standard table header and entire declared length must belong to one
readable ACPI reclaim/NVS interval; the existing root and RSDP ranges
and previously checked child ranges must be distinct. Every child
checksum is verified, including unrecognized signatures. The catalog
requires exactly one FADT (FACP signature) and MADT (APIC), with an
optional unique MCFG. It reports only success and whether MCFG exists,
not table addresses. This confirms header identities and checksums,
not the semantics of the table contents: no internal pointers, AML,
PCI routing, interrupt programming, driver activation or DMA grant
is involved. Any unavailable/inconsistent catalog is reported without
blocking the RAM boot. QEMU transfer qualification requires actual
root and child-catalog success, plus the optional-MCFG status, without
changing the release gate or permitting the actual SATA probe.

Ordinary owned-array fixtures check XSDT and RSDT catalogs with and
without MCFG, the two EFI ACPI region types, required identities,
checksum errors, incomplete ownership and ambiguous table identities.
No runtime firmware reads occur in the host fixtures.

### EFI resource table layouts

The same private firmware catalog now additionally qualifies the minimum
ACPI 1.0 FADT size, the complete sequence of MADT subtable envelopes, and
the MCFG allocation record size and bus-range ordering. The layouts follow
the imported ACPICA structures. Unknown MADT record types retain ordinary
forward compatibility when their record envelopes are complete. No address
is dereferenced from these payloads, and no MMIO, interrupt or DMA access
is authorized by this validation. The QEMU transfer test requires the
actual resource-table layout marker; the RAM boot and storage release
guard are unchanged. Host controls use ordinary owned arrays.

### Dynamic RS service startup boundary

Runcom CI 60 verifies the actual firmware resource-table layouts and
interactive login in both IPC profiles, while the serial console still
records the existing unsupported service fork (ENOTSUP). In particular,
a successful login is not proof that new drivers can be started. The
ordinary host VM/PM regressions now also verify that the existing RS
refusal leaves both process slots, accounting and VFS notifications
unchanged. No successful privileged child, device activation or expanded
authority is modeled by these tests. The production restriction remains
until a complete service lifecycle can be independently qualified.

### RS slot ownership at ordinary service creation failure

A service slot acquired before a successful fork now starts with no
published endpoint or PID. When releasing a slot, RS only clears the
existing registry entry if that exact record owns it, with the established
endpoint validation and array bounds. Late reply and executable-copy
cleanup retain their original ordering. The shared regression exercises
ordinary acquire/release and the reuse of an already released slot.
This preserves the existing service admission controls and does not
turn the unsupported native service fork into a successful operation.

### Startup accounting and service failure paths

The scoped native VFS copy boundary recognizes an actual pending ordinary
`F_GETLK`, `F_SETLK` or `F_SETLKW` request. It admits only that caller's
complete flock object, with endpoint generation and both mapped ranges
checked. Only GETLK may return the object, after reading it; ordinary
VFS authorization remains in force. INIT's read-only CTL_QUERY can
transfer the version descriptor and bounded output of the real request;
it does not follow auxiliary pointers or allow CTL_DESTROY. INIT also
validates the actual root string length, including its terminating NUL.
The shared VFS handler checks signed 64-bit bounds before arithmetic,
restricts unlocks to the requesting PID and reserves split capacity
before modifying records. The libc utmpx append path now locks and
unlocks the same absolute range regardless of its stdio offset.

The authenticated BIOS RAM trial requires the absence of the targeted
INIT/MIB/accounting errors and at least three 520-byte session records'
worth of data in /var/run/utmpx after login. This is a minimum size check,
not parsing or proof of persistent accounting. The ABI size is compiled
against the target headers. Both profiles run shared VFS and scoped
request regressions; the shared lock handler also compiles as ELF32.

RS bounds its temporary exec frame before allocating it, uses allocator
ownership on both success and failure, and checks file segment bounds
before copying. It no longer releases an active slot on a failed PM
termination request, refuses invalid service PIDs and stops reaping on
ECHILD or other wait errors (retrying EINTR). Transient executable
images are released after a loader attempt and pinning failures are
propagated. The shared lifecycle regression exercises actual RS
routines using inert host boundaries and optionally UBSan. These are
failure-path repairs, not a qualification of dynamic privileged fork,
exec, restart, device authorization or VM live update. The existing
native refusal and release gate remain in place.

CI 65 (commit 8bc10c59960b1ee768bf311a59c327f1bd0053b8) passed both
IPC profiles. The real BIOS login trial recorded UID 1001, native
AMD64, RAM file readback and cleanup, and the new session-record minimum
size, with none of the targeted INIT/MIB/utmpx errors. The independent
EFI login trial passed as well. RS still reports srv_fork ENOTSUP and
the strict native VM link still has the pt_ptmap dependency.

### Physical development EFI media

Set `AMD64_DEV_MEDIA_CHECK=yes` with the isolated `build.sh amd64-runcom`
operation to require the separate development media stage. In addition
to the existing prerequisites, it needs xorriso. NBMake builds the
native PE32+ loader with real NetBSD memory providers (without kernel
test hooks), and the actual host nbpax and nbmakefs sources. The
development loader selects the second UART for the user console, leaving
the first for kernel diagnostics. The media builder copies the actual
unmodified NBMake kernel and twelve boot images from the same isolated
build root, validates the ELF architecture and service checksums,
rejects repeated probe images and marks the output as development only.

The USB image has an MBR type-0xef 64 MiB FAT32 ESP at LBA 2048; the
UEFI-only ISO has an El Torito FAT16 boot image with the same files.
The build checks the partition bytes and complete FAT image readback,
and extracts the actual El Torito file and compares it. The QEMU gate
uses fresh OVMF variables for each boot, attaches only the read-only
USB or CD image, and requires firmware module loading and a real
AMD64 RAM-root login prompt. No target SATA disk is attached. This
stage does not include the full installer, installed-root boot, BIOS
boot from physical media, or disk persistence. No release artifact
is published and the existing architecture readiness check is unchanged.

Local host builds of NBMake kernel, loader, real services and login
userland produced the USB image and the CD FAT16 payload for each IPC
profile, with exact MBR/ESP readback and target ELF checks. The five
negative input controls passed for each profile. Local ISO mastering
and firmware execution require xorriso and QEMU; the new CI gate
performs them independently and does not infer a runtime pass from
the local image build.

CI 66 stopped in the new PE inspection before either media boot ran.
The revised inspection retains the strict closed ELF aggregate and
DLL-import checks, distinguishes linker-generated COFF section names
from executable imports, checks the PE relocation directory when the
ELF aggregate contains absolute pointers, and reports the failed
predicate and tool output. Both IPC loader builds pass locally.

Shared VFS sync now preserves the first mount/FS request error while
syncing unrelated mounts, and fsync returns the filesystem IPC error
after releasing the mount lock. The new host regression executes the
actual routines and tests lock failures, request failures and descriptor
errors. This is error propagation only: the MFS cache's writeback
failure handling, actual hardware flush, unmount and shutdown still
require end-to-end durability qualification.

CI 67 (3aa7b2145aefe96914588acda795e6d287b23171) passed both
profiles: actual read-only UEFI USB and El Torito ISO each reached the
RAM-root login prompt, and the independent BIOS runtime authenticated
bootqa and exercised the RAM filesystem. No SATA target was attached.

### Shared filesystem writeback
The shared cache retains unsuccessful and partially written blocks as
dirty, reports short writes, rejects reuse or cache resizing when
writeback has failed, and reports a busy dirty buffer. Independent
devices still get a flush attempt. MFS, ext2, and the filesystem driver
now return cache or request errors; ext2 also propagates short or failed
superblock and group descriptor transfers. VFS checks sync before
dismantling a mount. The actual-routine host regression covers failure,
partial and oversized responses, retry, dirty ownership, and callback
error propagation. Changed MFS, ext2, ISOFS, VFS and shared libraries
compile as ELF32/IPC56 and ELF64/IPC56, IPC120. The PUFFS callbacks
compile as ELF32; their AMD64 compilation still needs the native
machine/lock.h header path. These checks do not qualify persistent
flush, the final unmount transaction, or shutdown. No device
authorization or release readiness policy is changed.

### Ordinary native VM link and ordered device flush

CI 68 (b57545e9bb1686f69fa5536228b754db24810a1d) completed both IPC jobs
successfully. The subsequent ordinary AMD64 VM object set no longer
depends on the legacy page-table alias operation for an optional VM
replica: its native replica entry rejects the request before changing
state. It is not a VM live-update implementation. The strict host link
requires zero strong undefined symbols in the ELF64 executable, and
compares its contents against the normal qualification boot ELF. The
root, privilege, DMA and RS authorization policies remain unchanged.

MFS now requires the driver to complete DIOCFLUSH after successful
writeback on writable mounted devices, including before committing a clean
unmount. A failed clean commit, invalidate or close retains the mount
and root reference; if restoring the dirty marker fails, ordinary
requests are barred until a durable dirty marker can be restored. Raw
block fsync also syncs the owning filesystem and requires the actual
driver flush. The memory driver acknowledges only completed synchronous
RAM copies, not persistence. The superblock writer preserves the
partition bootstrap and bytes outside the superblock. Fault injection
exercises the real MFS, shared cache and VFS paths; it is not SATA
installation or a disk-reboot test. Dynamic privileged service startup,
native VM replica ownership transfer, full toolchain/userland builds and
the release gate remain separate prerequisites.

CI 69 (5e49ce8965da1667b9e0b1fae012bb91647df39a) passed both jobs.
The ordinary VM link and superblock preservation checks passed, both
physical UEFI development media reached the RAM-root login prompt, and
the independent NBMake BIOS kernel authenticated bootqa and verified
native AMD64 and RAM file readback/cleanup. It still reports
`RS: srv_fork() failed (error -86)` (ENOTSUP); there is no installed
SATA root or native release qualification.

### AHCI native partition buffers and final close

The blockdriver interface passes an iovec_t even for local partition
reads. The old AHCI cast to iovec_s_t truncated a SELF virtual address
to its 32-bit grant field. AHCI now preserves the full virtual address
and refuses remote values that do not fit a nonnegative grant ID before
mapping, retaining the existing physical-span and DMA aperture checks.
Final close retains the open and workers on failed flush, refuses new
opens until the outstanding flush is resolved, and requires confirmed
quiescence before acknowledging the last close during termination.
A lost medium cannot stand in for a failed flush. VND also uses the
actual callback and vector widths, rejects unrepresentable grants and
reply lengths before backing I/O, and propagates real fsync failures
for flush and force-write; configuration accepts any successfully
copied file descriptor. Production AHCI/PCI objects compile in both
UP/SMP configurations for ELF32/IPC56 and ELF64/IPC56, IPC120. VND
compiles under all three combinations. Host fixtures test the actual
callbacks, including a high SELF address and failed shutdown retry,
without enabling a physical device. These are storage prerequisites,
not a SATA runtime pass.

### Ordinary shell output completion

CI 87 confirmed the existing empty regular-file truncation in both BIOS
guests, but the next append and byte-count check failed. The specific
cause has not yet been established. The fixture now distinguishes append
open, output, byte count and ordinary read-only descriptor write rejection.
The imported shell previously marked only negative writes as output
errors and returned successful builtin status even on buffered write
failure. The completion path now detects incomplete writes, preserves
nonzero builtin status and consumes the output error before restoring
redirections. The host test exercises actual routines with short, failed,
interrupted and successful writes; the native guest must also reject the
ordinary write to a read-only descriptor and continue correctly. Existing
archive, login, memory and SATA qualification gates remain unchanged.

CI 88 confirmed the ordinary append open and the shell output regression
under sanitizers, but the following echo returned nonzero in both native
BIOS guests. We do not yet know whether bytes were written. On that exact
failure the new diagnostic checks byte count and content without converting
failure into success. An empty failed write is additionally compared with
a native `cat` of the fixed, public RAM-root marker and a separate ordinary
child-shell write, all into private disposable files. Only fixed diagnostic
categories enter the retained host log. The actual cat raw loop now treats
a zero return on a nonempty write as an I/O error rather than repeating an
unproductive write indefinitely; successful partial writes still complete.
The host fixture exercises 16 failure categories and success continuation;
these are not replacement native guest results.

Preparation for the ordinary static interpreter path shares the exact
native copied-frame validator in a private internal header. The VM still
independently validates before allocating and publishing its candidate
root. The extracted validator rejects reversed stack bounds, and the
actual `minix_stack_build_at` round-trip fixture checks interpreter name,
script path, original nonempty and empty arguments, ordered environment,
`ps_strings`, input immutability and refusal without publishing output
when capacity is insufficient. Neither the VFS script admission nor the
RS service fork/exec authorization is changed by this preparation.

CI 89 confirms an empty file after the failed ordinary shell append in
both actual BIOS guests; the independent native cat attempt also failed
without a recognized stdout error. The precise runtime cause is not yet
established. A separate concrete MFS defect was confirmed by the actual
source regression: a failed source copy could touch cached file data and
mark it dirty, or allocate a new block before the source copy succeeded.
An MFS instance processes one fsdriver request at a time; it now stages
one admitted chunk in a bounded static buffer sized by the unsigned-short
on-disk block-size field before obtaining a file block, then copies the
complete bytes into the cache. An unsuccessful source copy returns its
existing error with the old file block unchanged and no new allocation.
The ordinary host fixture requires successful existing, cross-block and
new-block writes, and unchanged file content on a controlled failed
source copy. This does not bypass grants or change the device lifecycle.
The static buffer avoids a large stack frame; both native profile capacity
checks remain mandatory. No SATA or native archive success is claimed.

### Archive I/O follow-up

Native runcom CI 90 (both IPC profiles) reached the verified payload and
actual TAR creation after the MFS staged-copy repair; the next failure was
the combined gzip step, not a proven compression-code defect. The archive
gate now distinguishes compression, integrity test and decoding, retaining
only allowlisted fixed failure categories. Independently, the actual gzip
compression functions must return failure on failed output, release the
initialized zlib stream, obtain input metadata even in stdout mode and
retain the original on unsuccessful file publication. Ordinary local
fixture tests exercise write/trailer, metadata and close failures, exact
stdout timestamp and actual gzip round trips; hosted ASan/UBSan remains
required. RAM archive qualification does not certify SATA or installation.

The checked-in zlib compressor with gzip's normal window and memory level
requests 268096 bytes in five allocations, plus two 65536-byte gzip
buffers: 399168 bytes before allocator overhead. The prior 256 KiB
ordinary exec heap cannot accommodate that workload. A bounded 512 KiB
initial private heap now leaves sufficient measured headroom; service
heap reservations, exact existing page inventory, unmapped guard and
exec grants are unchanged. The actual loader test checks all zeroed
RW/NX heap pages, untouched frame, capacity refusal and full rollback
on allocation failure. This does not yet demonstrate native gzip success.

### Restore qualification

CI 91 passed actual authenticated RAM-root TAR creation and gzip
compression, integrity verification and decompression for both IPC
profiles; toolchain 20 also passed. Plain pax extraction was the next
failure. The fixture now independently checks the decoded archive size
and listing, separates directory entry from extraction, and reports
only fixed restore failure categories, including observed absence of a
random character-device node after signal exit. No weak entropy fallback
or extraction bypass is provided.

Separately, pax must not publish incomplete temporary files. Actual
restore/copy tests cover interrupted read/write, checksum mismatch,
sparse trailing-byte failure, close and rename errors, successful
publication and the direct hard-link route. Failure retains any existing
target when a private temporary file is used; direct hard-link writes
cannot be rolled back atomically. Hosted sanitizer tests remain required.
This is not yet a qualified native installation.

### Random service preparation

CI 92 passed the new hosted pax restore tests but both native guests
returned after the gzip milestone without a specific failure receipt.
The next run distinguishes decoded size, archive listing and entry into
extraction, and retains only an exact observation of the random device
node's presence or absence. This observation is not proof of entropy.

The real random service is built in a separate link-only native gate
from the five production Makefile units and existing real libsys,
libchardriver and libminc providers. The reduced root and twelve boot
service manifest remain unchanged. The actual old Rijndael source
failed strict 64-bit compilation on pointer narrowing; the corrected
alignment tests use uintptr_t and the real AES-128/192/256 public
known-answer tests cover every byte alignment. The canonical MAKEDEV
inventory is tested in print-only mode and the actual read callback
must refuse an unseeded driver without copying bytes. No device is
created, no service is enrolled, no authorization or entropy policy
is relaxed, and no weak fallback is used. Actual native service
activation and reliable secure entropy still require the proper
RS/PM/VM lifecycle.

### Entropy policy and installed seed rotation

The production random code mixes ordinary writes, saved state and the
existing authenticated VirtIO ingress without assigning entropy credit.
Boot no longer writes public binaries or the date to seed the device.
On AMD64, the existing timing estimator contributes to the pools but
cannot establish a seed: the driver requires a complete 256-bit batch
from a trusted CPU/hypervisor RDSEED implementation, or its RDRAND
CSPRNG when RDSEED is unavailable. CPUID gates instruction execution;
short, failed and repeated-word batches cannot seed the generator.
Neither instruction is silently substituted by timestamps or static data.
The legacy i386 timing estimator remains in use, but ordinary writes no
longer establish seeded status on either architecture.

The installed startup waits for a successful 32-byte device read before
network startup, then rotates state only after collecting a complete
1024-byte seed in a private temporary file and renaming it. The prior
file is preserved if reading or publication fails. Shutdown uses the
same rotation. A VM which exposes neither trusted instruction must
continue returning EAGAIN; this includes configurations of QEMU that do
not provide those features. Explicitly trusted virtual entropy and
actual dynamic random admission have not yet been qualified. Host
fixtures test failed and partial batches, repeat refusal, real AES pool
output, state reset, zero-credit ingestion, and safe state rotation;
these are not evidence of physical randomness or native service start.

### RS clone and failed-restart ownership

The existing reincarnation path must not use a process-table index before
`create_service` has obtained and registered a new endpoint. Clones now
use the canonical NONE endpoint, remain unpublished and do not inherit
pending caller replies, termination flags, or transient executable
ownership. An unsuccessful privilege snapshot returns its error without
publishing a clone or changing the source privilege record. Restart
accounting is updated only after successful creation and startup; the
original instance remains owned by its independent cleanup path. The
hosted regression tests the actual clone and reincarnation functions,
including allocation and privilege-query failure and repeated startup.
This does not admit a privileged native fork or weaken any kernel gate.

### Service fork result identity

PM returns the newly created child endpoint (including its generation)
in the same successful service-fork reply to both parent and child.
The RS creation and replica paths consume this result directly rather
than performing a separate PID lookup that could panic after VM and PM
had already committed the child. The previous libsys interface remains
available; the IPC message size and existing RS-only authorization are
unchanged. Host tests use the actual PM implementation and libsys
wrapper, checking refusal without publication, success with a nonzero
endpoint generation, and unchanged caller output on error. This is
transaction bookkeeping, not evidence that native privileged VM fork
or native service exec is supported.

### Early archive restoration and entropy

The reduced RAM root has no random node. On AMD64 only, when opening
/dev/urandom returns ENOENT, libc can seed its existing arc4random PRNG
with a full 256-bit batch from the same CPU source as the random driver.
This requires a trusted CPU or hypervisor. The archive QEMU configuration
explicitly exposes RDRAND. Other boot probes retain their existing CPU.
A missing CPU source, incomplete or repeated words, access denial, EOF
or persistent EAGAIN from an existing device still fail closed. No archive
tool skips temporary file creation. The host test executes libc and SHA-256
with controlled I/O boundaries for both IPC profiles. Neither that test
nor the early CPU path qualifies dynamic RS startup or the installed device.

### RS memory ownership and retirement

VM records the static RS construction image before binding and verifies
its pinned regions against the sealed root. Failed binding rolls back
the unpublished metadata. A self-pin request from static RS checks
the current binding, all pinned and anonymous region references and the
separately owned brk extension, including duplicate physical frames,
virtual overlap and the 1024-page fork inventory limit. Boot-service
anonymous pages remain confined to the service arena. No user mapping
permission is granted to RS. Privileged fork admission remains disabled.

Before reclaiming an exec predecessor or releasing two images on exit,
VM compares the complete physical inventories including anonymous pages.
Any shared frame prevents freeing either image. The hosted tests cover
both pinned and anonymous collisions, refusal without release and retry.

### Archive metadata and publication

Native VFS fetches the two rename names separately, even for short
names. The kernel now records both bounded input ranges from a single
delivered rename request, together with the caller endpoint generation.
Timestamp updates and non-inline chmod use their own exact input range.
The same VFS checks on ownership, directories and permissions apply.
No new write-back range is granted. The archive test reports a fixed
failure category before attempting cleanup and still requires both
restores, content comparison and successful cleanup.

### Archive fixture RAM capacity after CI #103 and #104

CI #103 confirmed `No space on device 1/6` in both IPC profiles during the
private archive fixture with 16 free 4 KiB MFS blocks. CI #104 built the
deterministic 64-free-block archive images (9,089,024/9,093,120 bytes,
IPC56/120), but the memory service required 2,267/2,278 image/stack pages
plus 64 heap pages, exceeding the unchanged 2,304-page per-service limit.

The opt-in archive root now reserves exactly 24 free blocks (eight extra
over the ordinary 16). The fixture removes verified scratch files as
soon as they are no longer needed, retaining both restored payloads for
the final exact comparison. The independent MFS checker validates the
archive-specific reserve and rejects the former 16-block archive image.
Predicted image sizes are 8,925,184/8,929,280 bytes, memory service
2,227/2,238 image/stack pages plus 64 heap (13/2 pages of margin), and
aggregate 4,917/5,038 pages against the unchanged 5,120-page limit. Actual
loader checks remain authoritative; ordinary and minimal roots are
unchanged. This is RAM-root fixture capacity, not SATA/release
qualification; secure random readiness remains independent.

### Native RS image preflight

After CI #105 the ordinary RAM-root archive fixture is verified in both
IPC profiles. The next preparatory step separates reading and validating
the static ELF64 image from process creation. RS reads a temporary image
(or uses the existing retained copy) and checks it with the real libexec
parser before `srv_fork_endpoint`. A temporary image is released exactly
once on refusal or setup failure; retained shared images keep their
existing ownership path. The host test uses inert records to check
ordering and ownership, not actual service startup. Existing RS/PM/VM
authorization, unsupported process-creation refusal and SATA/release
requirements remain unchanged.

### RS instance ownership on refusal

Release of a service record now clears its reciprocal replica/version
links only when the other record still refers to this owner. An image
preflight or process-creation refusal therefore leaves the existing
service record independent of the released record. Its endpoint receipt
is cleared after the existing guarded registry removal. The host test
covers refusal bookkeeping, reuse and preservation of another owner's
links. This does not activate a service or change RS/PM/VM admission.

### RS update preparation allocation ownership

The existing state preparation now retains ownership of its temporary
expression and IPC metadata allocations until all preparation succeeds.
On an ordinary allocation or copy failure both temporary buffers are
released and the destination descriptor remains empty. Successful
preparation transfers the same data to the existing descriptor cleanup;
grant handling and authorization are unchanged. The inert host test
checks allocation/copy failure, success and repeat preparation without
starting any service or changing the native process-creation refusal.

### Ordinary guest repeat-exec and refusal

The opt-in authenticated bootqa archive fixture additionally requires a
same-process shell exec chain through four successful image replacements.
Every replacement checks the original PID; the last reads the unchanged
fixture through inherited descriptor 3. A separate child must report the
ordinary missing-executable exit status 127; the parent must still read
identical fixture data. The host requires the exact additional receipt
before accepting archive completion. This probes ordinary user process
lifecycle, not post-stage injected rollback, privileged service creation,
or SATA/release readiness. The fixture still occupies four MFS blocks;
existing fixed memory and free-block limits are unchanged.

### Independent SATA persistence evidence (after CI #109)

Native runcom CI [#109](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53145086135)
qualified commit `d0578291574a75ce87681379ef02e0b9f6277575` in IPC56 and IPC120.
This is the native RAM-root login and ordinary repeat-exec baseline,
not an installed-disk qualification. Dynamic service admission remains
unsupported; the BIOS installer refusal is unchanged.

The actual disposable AHCI probe now also accepts
`--verify-only /dev/c0dN NONCE` in the MINIX guest. It opens the whole
device read-only with the existing no-symlink rule, independently checks
the exact 16 MiB geometry, then compares every byte with the previously
written fixture. Only a successful comparison and close emits
`MINIX_AHCI_PERSISTED_READ_OK`. No sector write or flush is issued in this
mode. The separate ordinary write/flush run must still succeed and emit
`MINIX_AHCI_READ_WRITE_FLUSH_OK`; a later read-only receipt cannot replace
a failed flush. For a persistence claim a future QEMU test must use the
same verified disposable image and nonce across two independent guest
boots, including host comparison of the complete image after QEMU exits.
Neither marker alone establishes that a reboot occurred.

Both IPC runcom jobs now require the ordinary host fixture, the actual
guest branch exercised against inert file adapters (not MINIX runtime),
and the installed-SATA host checker regressions. Local execution passed
all three groups, including 54 installed-SATA evidence controls; local
xorriso was unavailable, so ISO extraction alone used the existing
protocol stub. The hosted jobs must repeat the real extraction check.
The probe remains separately linked and absent from the ordinary RAM
root and installer stage. No RS/PM/VM gate, boot limit or installer
protection is changed. Actual PCI/AHCI activation, flush on a MINIX
guest, clean installation and independent BIOS/UEFI SATA login remain
unverified.

### RS cleanup ownership and AHCI port identity (after CI #110)

[CI #110](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53150674001)
passed IPC56 and IPC120 for `c32132fae41a3affe0ac7e37be38ad47bc64b26f`,
including the hosted probe and installed-image controls. It still does
not constitute an actual native SATA installation.

Review of the actual AHCI device mapping confirmed that a repeated
port in an explicit setting could produce two device numbers for one
port while the reverse mapping identified only one of them. The real
old routine reproduced the inconsistency in an inert host fixture.
The driver now validates a temporary forward map against the actual
implemented-port mask before allocating port buffers or enabling PCI
bus mastering. It rejects duplicate or unimplemented ports, malformed
lists, overflow, excess entries, and failed/truncated parameter reads.
Only an absent parameter selects the original ascending implemented-port
default. A valid explicit mapping preserves the supplied order and
existing numeric base syntax; an explicit empty list maps no devices.
The full instance number is used in the configuration key. Both
directions are installed together only after complete validation.
Existing startup tests execute this actual routine and check that no
part of the map changes on refusal. No PCI authorization or DMA bounds
are relaxed.

The actual deferred RS cleanup previously cleared a peer's instance link
without checking whether the reciprocal link still referred to this
record. The new inert test failed against the old source. The cleanup
now removes only reciprocal links still owned by the retiring record,
as the existing free-slot path already does. The same test also checks
ordinary reciprocal removal and repeat cleanup behavior. It passed both
normal and UBSan host runs; the AHCI startup, open/close, quiescence and
scratch evidence host tests passed too. These are concrete production
correctness fixes shared by i386 and AMD64, not an admission of native
privileged fork or a qualification of actual AHCI activation.

### RS initial frame ownership after CI #111

[Native runcom CI #111](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53153529291)
passed both IPC profiles at `a42b074c0619f5dc2e34be2570bf902e3f9eb134`.
The native service path previously checked only the ELF image before
fork; it allocated and constructed the argument/environment frame after
creating and configuring the child. RS now prepares both before the
first process acquisition. It uses the validated ELF plan's actual
stack bounds and the existing bounded native libc stack builder, converting
positive libc errors to MINIX status codes. Scratch allocations start at
4 KiB and grow only within the existing stack/ARG_MAX/int limits.
Failed attempts free scratch, and the successful frame is private to the
start attempt, passed unchanged to the loader, and released exactly once
on fork refusal, privilege or scheduler setup failure, and exec completion
(success or failure). A retained shared executable image is not released
by this path. The historical i386 path is unchanged.

The host regression exercises actual RS preparation and creation code with
inert parser, stack-builder, process and IPC adapters, including a failed
second allocation, exhausted stack budget, zero/negative fork returns,
privilege and scheduler errors, loader failure and pin failure. It passes
with and without UBSan. The existing actual libc stack test also passes;
the changed RS units compile against the installed ELF32 and ELF64 SDK.
The full eight-unit RS service also links as static ELF64 without strong
undefined symbols in the GCC host model in IPC56 and IPC120 (not run).
This is preparation and ownership, not new service admission. The existing
native privileged fork refusal and legacy loader incompatibility remain;
no PCI/AHCI activation or independent install/reboot is claimed.

### Kernel-confirmed dynamic root retirement after CI #112

[Native runcom CI #112](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53157502836)
passed 2/2 (IPC56 and IPC120) at `2554ea5df1a801423a513fedb8c6024cd47f627d`.
Previously the native VM exit path relied on the PM ordering of
`SYS_CLEAR` and `VM_EXIT` to infer that a live kernel root had been
retired, then validated its own frame inventories. The native kernel now
records the exact dynamic endpoint and previous kernel root when it
successfully retires that address space. The authenticated VM must
check this receipt against the empty kernel slot before freeing either
the live image or its already retired predecessor, and acknowledge it
only after all owned pages and private metadata have been released.
The kernel also refuses reuse of a slot with an outstanding receipt.
This is a fixed-size, VM-only internal VMCTL operation, with no address
export, mapping, process creation or privilege grant. The existing
kernel PM authorization and native ordinary-user-only exit admission are
unchanged. VM refuses to release an endpoint with its own staged exec
record; an unrelated transaction is not altered. Negative receipts leave
both VM inventories intact. An acknowledgement failure after irreversible
release is fatal rather than silently reusing ambiguous state.

The host regression executes the actual kernel receipt predicate and VM
retirement coordination with inert process and page records. It covers
live slots, other generations and roots, incomplete kernel root fields,
wrong caller, acknowledgement before check, successful single-image and
predecessor release, denied receipt with retry, and duplicate ack. It
passes with and without UBSan. No native service creation admission is
added; actual PCI/AHCI activation and installation/reboot from SATA remain
unqualified.

Native PM also checks the active VFS exec owner before copying metadata.
Previously a denied copy or stale endpoint in `PM_EXEC_NEW` could panic
PM before the transaction validation. It now returns the native status
without changing process metadata. RS requests must name a live dynamic
privileged child of RS, with matching metadata endpoint, unchanged
credentials and a bounded nonempty argument frame. RS restart also
requires that the exact child already accepted newexec; stale, ordinary
and unprepared targets are rejected without executing or signaling them.
This narrows the existing PM path; it does not authorize any kernel copy or service exec.
The original i386 PM path is unchanged. The actual PM host-model tests
pass for both IPC profiles, including stale, wrong-owner, denied-copy,
retry and service metadata rejection cases. The native kernel core and
VM/RS production link gates also passed for IPC56 and IPC120 in the GCC
host model (not a MINIX runtime). The altered PM and common VMCTL units
compile for ELF32 with native gates excluded.

### Detached native RS service image construction (after CI #113)

Runcom [#113](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53160884751)
qualified both IPC profiles at `e69fdff1eb9ed50b833c6935e3c526f9997a8cf7`;
the cross-toolchain [#24](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53160884807)
also passed. That baseline is still RAM-root boot, not SATA installation.

An authorized RS start now passes the actual prepared ELF64 file and
initial frame to VM using three short-lived read-only direct grants.
VM accepts the new `VM_PROCCTL` operation only from the exact boot RS
endpoint with its live sealed root, zero flags and the exact descriptor
size. The existing VFS-only native exec stage/commit/abort authorization
is unchanged. Both paths use the same 1 MiB file and 64 KiB frame limits
and 128 KiB initial stack; the detached image has the existing 512 KiB
heap and per-image page bound. VM loads the real static ELF into a new
private page-table arena, retires each writable staging alias, checks
the frame ABI, and discards the matching detached leaves and empty
arena on refusal. On a failed grant/read/allocation nothing is
published. RS revokes all acquired grants and releases the temporary
file/frame even on refusal. The existing retained-image ownership
path is unchanged.

This is construction and rollback, not service activation. Until a
separate PM/kernel service-admission transaction exists, VM returns
ENOTSUP after release, and RS cannot interpret even an unexpected OK
as a receipt or proceed to the legacy fork/exec. No new service
endpoint, privilege, DMA allocation or device/driver access is granted.
The host tests exercise actual dispatch/input/orchestration against
inert adapters and the separate real loader/rollback tests. The
runcom completion lane additionally requires the real serial release
and RS ENOTSUP receipts in its BIOS and EFI guests, from the existing
RTC service start attempt. Current candidate runtime verification is
pending; there is still no PCI/AHCI activation or SATA-root install.

### Complete detached inventory validation before rollback

Following CI #114, detached-image release now validates the complete
inventory before removing any leaf or returning any payload frame.
This shared helper is used by ordinary native fork/exec rollback and
independent RS image release. The existing per-leaf release checks and
fatal refusal remain authoritative. The inert host regression uses
only ordinary valid records, requires all lookups before the first
unmap, verifies release order and cleared metadata, and includes the
empty inventory. This preparation does not create an endpoint, grant
privileges or activate a service; SATA installation remains unqualified.

### Private ordinary PM fork metadata preparation

The native ordinary-user fork path now prepares a private child metadata
record before requesting VM fork. The real PM slot, signal-action table,
PID allocator, accounting and VFS remain untouched until the existing
VM operation succeeds. The scratch record has no endpoint or PID and
is cleared on both outcomes. Existing ordinary identity, flags, tracer,
scheduler, timer, signal and accounting behavior is preserved. The
legacy service fork paths and i386 remain unchanged. The source-host
regression exercises the ordinary entry point on inert records and
checks ordinary failure and success; no privileged launch or new
publication receipt is introduced by this preparation.

### Detached service rollback receipt consumed by RS

The existing native RS-image VM_PROCCTL operation now returns only an
operation-specific released-page count in its existing LEN field after
complete release. M1 and FLAGS are zero; earlier refusals return zero
receipt fields. No address, endpoint allocation, privilege or new IPC
layout is introduced. Both IPC widths already contain these long
fields. RS validates the synchronous receipt and logs confirmation only
after revoking every temporary grant. A zero count is an earlier refusal,
not confirmation; unexpected success or an inconsistent receipt remains
an error. A complete release still returns ENOTSUP and cannot start a
service. BIOS and EFI qualification now require matching VM and RS
release counts in addition to the prior refusal. This establishes only
rollback ownership across RS and VM, not admission, AHCI activation or
SATA installation.

### Private PM metadata for the existing RS-only fork request

The existing native RS-only PM fork path now prepares a private child
metadata record before the VM request. The legacy identity assignments,
flags, tracer, scheduler, timer, and signal semantics are preserved;
the temporary record has no endpoint or PID and does not own a live
slot or signal-action table. VM refusal clears all scratch bytes without
changing the actual PM table or accounting. The existing post-VM path
would copy the same metadata only after its existing VM success boundary;
no new publication path, privilege grant or authorization is added.
The host regression checks the prepared fields and repeated authorized
refusal only, not a synthetic successful privileged launch. The VM gate
and i386 legacy path remain unchanged.

### Distinct native RS-to-PM validation-only request

An existing authorized RS start now checks PM metadata preparation and
current free-record capacity via a distinct native-only PM opcode before
transferring the detached image to VM. The request uses the existing
uid/gid message layout; the reply is status plus an explicit no-endpoint
value. Only the exact authenticated active RS record is accepted.
The private metadata is cleared before returning; the observation of a
free record is not a reservation. No PID, actual PM slot, kernel process,
VM root, VFS relationship or privilege is acquired by this operation.
Older PM implementations reject the distinct opcode rather than treating
it as fork; RS has no legacy fallback. Existing i386 call count, fork
opcode and IPC layout remain unchanged. Both guest lanes require the PM
validation receipt and the matching detached VM/RS release receipts,
followed by ENOTSUP. This is coordinated validation only, not service
admission, AHCI activation or SATA installation.

### Native VFS inheritance before publication

The existing native PM-driven VFS fork now prepares the inherited file
and directory references in a private record, preserving the child
slot's lock and existing descriptor/credential/tty inheritance.
The parent blocked-state invariant is checked before any reference
increment. All file and directory counter increments are preflighted,
including multiple descriptors for one filp and a shared root/cwd.
The main-thread reference increments do not suspend. Only after all
increments does the existing child slot become visible; parent worker
associations and stale pending-message data are not inherited. No new
worker-idle rejection is added. An inert source-host test checks valid
shared/distinct references, exact counts, and that the child slot is
unchanged until directory acquisition completes. The i386 path and
PM-only fork authorization remain unchanged. This is ordinary VFS
resource ownership, not privileged service admission or SATA readiness.

### Installer metadata: exact transfer and durable completion

A clean installation must not advance after an incomplete partition
table or filesystem write. The production MBR partition utility now
rejects short metadata reads/writes, propagates its first I/O error
through close, and requires successful `fsync` before reporting success.
Only regular image files may use synthetic geometry; a device must
return actual geometry and the resulting MBR sector range must fit its
32-bit fields. GPT remains the path for larger layouts.

The production MFS formatter now requires a successful descriptor-scoped
flush after its last-block media check and once more after creating all
metadata and payload, followed by checked close. A failed geometry query
must not be treated as an empty image: native libc size discovery returns
regular-file length or real device geometry, preserves the first error,
and closes its descriptor on each path. The formatter no longer opens
a redundant descriptor while obtaining the native device size. Insertion
prints its byte count only after successful final flush and close.

The ordinary host fixture uses the actual partition and mkfs sources to
create an MBR in a private 128 KiB regular image, then insert a 64 KiB
MFS with a file. The result is byte-identical to the independently
formatted image; independent inode/directory and payload readback
checks the file. The MBR/boot prefix and disk tail are preserved, and
the host test checks failures from short transfers, flush and close.
Both ordinary and UBSan runs passed, together with actual MINIX
ELF32 IPC56 and ELF64 IPC56/120 compilation and native-header size
helper and partition geometry executions (ordinary/UBSan) at both IPC widths. The runcom gate repeats these
qualification tests without touching a physical disk. This does not
claim power-loss atomicity, guest AHCI runtime, native installation,
SATA persistence or removal of the release readiness gate.

### Native installer filesystem trial in the authenticated RAM root

The next BIOS runcom archive lane also stages the already linked native
`mkfs_mfs` and `cmp` from the exact profile-matched installer inventory,
and an independently host-formatted 32 KiB MFS reference. Its fixed
payload is owned by UID/GID 1001. The root checker requires exact bytes
for each added artifact and retains the prior 24 free-block scratch
reserve and existing global image limits. The ordinary boot and release
root stages are unchanged.

After the prior archive and repeat-exec checks and cleanup, bootqa
creates a fresh private ordinary file using the actual AMD64 formatter,
requiring its media-test and final flushes, compares every byte with
the host reference using native cmp, runs the existing native fsck.mfs
without repair options and compares the image again. Host acceptance
requires the new exact installer receipt before the final success;
BIOS boot in both IPC profiles repeats this separately from the prior
archive checks. The host command fragment, actual host-format reference
and prompt parser tests passed locally (normal and UBSan formatter);
full guest execution and memory-budget verification require hosted CI.
This is a writable RAM-file installer-tool trial, not AHCI I/O,
mounted SATA root, clean disk installation or release qualification.

### Installed SATA root identity, separate native EFI build profile

The native installer inventory now includes the real two-object
`cdprobe` root locator. Both x86 data models compile the normal sources,
and the AMD64 static link/stage must include all thirteen installer
utilities with matching profile and byte inventory. The locator keeps
MBR/GPT identity resolution by the observed disk signature or ESP GUID;
read/close failures cannot produce a successful root result. A host test
uses actual partition, gptsetup and cdprobe tools with ordinary regular
images and a read-only local device-name adapter: MBR and GPT each
resolve after moving from slot 0 to slot 3, duplicate local identities
and failed close are refused. Normal and UBSan passed, along with
production ELF32 IPC56 and ELF64 IPC56/120 object builds and partial links.

The AMD64 native EFI loader additionally has an explicit, build-only
installed SATA profile. It obtains the loaded ESP's device path and exact
length from firmware, accepts only the fixed SATA MBR/GPT ESP identity
rather than the controller's port number, retains the raw identifier's
byte order and passes an exact `rootmbr` or `rootesp` plus `ahci=yes` to
the existing parameter buffer with the unchanged console fields.
Missing or unrelated storage identity is refused, not substituted with
a guessed disk. Firmware must provide Device Path Utilities. Normal and
UBSan valid-data trials prove that moving the SATA port preserves the
selector and insufficient output or a removable path publishes none.

The actual NBMake development and separate installed PE32+ profiles
both built locally for IPC56 and IPC120, including the existing
closed-import and relocation checks. Runcom repeats both builds;
the installed profile cannot be exported through the development-media
builder. It is not booted, installed or advertised as release media:
native RS/PCI/AHCI, real RAM-to-SATA root switching and disk login
remain separate qualification requirements. No release gate or BIOS
installer refusal is removed.

CI117 built all thirteen installer object sets for both IPC profiles
but stopped in the hosted UBSan short-read fixture: the expected
test-linked interception was not reliably observed. The host fixtures
now compile the actual production translation units with explicit
test-only syscall adapters, after their system declarations, and retain
fortification and UBSan. Each required ordinary I/O failure additionally
needs its exact injection receipt, not merely a nonzero program exit.
The regular-image MBR/MFS and root-identity trials pass locally in
both fortified normal and UBSan configurations. Production source,
native build and service/installation gates are unchanged by this
test portability correction.

### Independent bounded RAM-root archive and installer boots

CI118 passed the fortified host installation metadata/root-identity
tests, target utility build/link and actual combined MFS image checker.
The combined login RAM filesystem was 9,203,712 bytes (IPC56) and
9,207,808 bytes (IPC120); the MEMORY service required 2295/2306
ELF/stack pages plus 64 heap pages, legitimately exceeding the
existing 2304-page per-service manifest. The test stopped before
guest execution as intended.

Instead of increasing that limit or reducing scratch space, runcom
now creates two independent authenticated RAM roots: the previous
gzip/pax archive and ordinary repeated-exec fixture, and a separate
native mkfs/cmp/read-only-fsck fixture. Both embed the same smaller
earlier MEMORY service, never each other. Each must independently
pass the existing service and total boot-memory admission limits,
retain exactly 24 free MFS blocks, validate the disjoint tool
inventory, and boot freshly using the same actual kernel, init
and eleven service images except for the separately linked MEMORY
module. Both BIOS receipts are required; the ordinary EFI and
development media trials use the archive root and are unchanged.
Neither is an installed SATA root or a release.

The actual prototype-generation fragment, real host mkfs and
independent checker were exercised with ordinary distinct file
contents for both new shapes, normal and UBSan, with all allocation
maps and exact free blocks checked. This larger ordinary layout
also exposed a signed-shift undefined operation when setting the
highest bit of a bitmap chunk; using the existing unsigned bitmap
type fixes it without changing disk format. Host console pipe tests
and independent receipt parser checks both passed. Actual hosted
native execution of both roots remains required.

CI119 independently passed both RAM-root memory manifests:
the installer-only loader totals were 4832 (IPC56) and 4952 (IPC120)
pages against the unchanged 5120-page reserve. The ordinary archive
BIOS, EFI boot and development media succeeded. Both independent
installer BIOS guests authenticated, completed native formatting,
and stopped during the subsequent exact readback comparison. The
next fixture distinguishes regular-file existence and size from
comparison errors, requires both regular and streamed native cmp
readback, and records only fixed comparison failure regions when
needed. The original comparison is still mandatory: the streamed
diagnostic cannot turn a previous failure into success.

CI120 narrowed the installer failure in both IPC profiles to
`INSTALL_MFS_CMP_REGULAR_ONLY`: both image sizes and the complete
streamed comparison matched, but ordinary two-file cmp failed.
The native AMD64 VM admits qualified anonymous maps only and does
not yet qualify file-backed mmap. The production AMD64 cmp regular
path now directly uses its existing buffered descriptor comparison;
the i386 mapped path and all VM permission rules remain unchanged.
The ordinary and streamed image checks remain mandatory before the
read-only fsck, and the final unchanged-image check still applies.
Host checks build the real cmp sources in normal and UBSan modes,
require no mmap/munmap imports in the AMD64 model, and cover equal,
different, empty, offset and multi-chunk comparisons. The native
guest trial must still confirm the correction and actual fsck.

CI121 reproduced `INSTALL_MFS_CMP_REGULAR_ONLY` in both profiles even
with the real buffered regular cmp path. Therefore unsupported file
mmap is not a proven explanation of the remaining regular-compare
failure. The ordinary comparison is still mandatory; fixed diagnostic
categories now distinguish its exit status and descriptor-stat/open
operations without exporting guest output.

Native file-backed mmap is a separate development milestone. The
existing i386 mapped-file implementation can be reused, but the
AMD64 sealed root admits only qualified anonymous user regions and
its fork/exec/retirement inventory currently recognizes those plus
the pinned image. File mappings must participate in the same live
region accounting, file-reference lifetime, normal page-fault
handling, unmap and process cleanup; private writable mappings must
not modify the file. Do not remove the sealed-root admission guard
or treat an anonymous snapshot as MAP_SHARED. The common VM currently
rejects writable MAP_SHARED even on i386, so that extension requires
its own coherence and writeback milestone.

`releasetools/test_amd64_file_mmap.c` defines the first ordinary
file-mapping acceptance contract: shared read-only and private
read-only mappings with nonzero file offsets, live mappings after
descriptor close, repeated unmaps, and private writable mapping with
unchanged backing file. Its host normal and UBSan runs are a sanity
check only. Both native IPC profiles must execute this same test,
followed by fork/exec/exit lifecycle and normal file-system regressions;
until then the existing VM restrictions remain in effect.


### Native file-mapping and regular comparison gates

CI123 compiled the file-mapping contract for ELF32/ELF64 and both
installer RAM guests authenticated, but the normal comparison still
reported `INSTALL_MFS_CMP_REGULAR_ERROR` in both IPC profiles.
It has not established a VM or MFS root cause. The new qualification
candidate links the ordinary mapping test against the actual target
libraries, embeds it only in the installer qualification root and
requires its precise native result. The ordinary test now exercises
fork after descriptor close, private copy isolation in the child,
and exec/exit with a live mapping. It uses an exclusive disposable
file in the private directory rather than needing early entropy.
The independent MFS check still runs after a mapping failure;
neither check may substitute for the other. The MFS image checker
requires the exact probe bytes with unchanged runtime reserve and
boot-memory admission. Normal cmp distinguishes open and read errors,
and the fixed failure classifier scans the entire diagnostic instead
of only its first line. No raw guest diagnostics are exported.

These changes qualify test coverage and diagnostics, not production
file-backed VM support, successful fsck, AHCI or installation. Host
normal/UBSan mapping tests and the receipt-parser selftest passed;
native links, both QEMU profiles and i386 regressions still need CI.


CI124 compiled the extended mapping program against actual ELF32
and ELF64 target headers in both IPC profiles, then stopped at the
host installer script fragment: it had not staged the new executable.
The host fixture now builds the identical source using host libc and
requires its successful run; the independent synthetic MFS layout
test includes the new member and continues to enforce exact reserve.
Both complete real host partition/MFS trials, including I/O fault
injection, Fortify and UBSan, passed locally after this correction.

A further common VM prerequisite is fixed before enabling file maps:
the asynchronous VFS request queue used a fixed 70-byte callback
state although IPC120 mmap passes a complete 128-byte message.
The queue now allocates aligned callback state separately from the
request node, bounds the copy, and releases both allocations upon
reply or allocation failure. Compile-time checks keep both objects
within the existing slab limit, without changing that allocator or
VM admission rules. An isolated host test executes the actual queue
body with 64- and 128-byte message envelopes, verifies copied state,
queued completion and allocation rollback, and passes normal/UBSan.
Native VM compilation and runtime validation remain separate.


CI125 passed the complete revised host formatter/comparison and
layout checks and all four isolated VFS queue cases in each IPC job.
It then stopped in the host console pipe fixture because that fixture
still supplied the old installer receipt sequence. The pipe test now
requires a real parser receipt for the additional mmap phase and
rejects both a missing receipt and an explicit failure followed by
an MFS success. The updated pipe fixture passes locally; the native
QEMU gates remain mandatory.

### CI 126: independent native installer findings

Both IPC56 and IPC120 built the real file mmap probe and installer-only RAM root, reached the authenticated shell and reported `ARCHIVEQA_FILE_MMAP_FAILED_OTHER` and `ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_READ_REFERENCE`. The latter narrows the ordinary comparison failure to the buffered reference-file read; the stream comparison still succeeded. It does not establish a VM or MFS root cause. The next probe reports fixed setup, flush and mapping failure stages and reference-read error classes without exposing file contents. The VM VFS queue now retains ownership of a successful FDLOOKUP until the mapping callback accepts it; for an unsuccessful mapping or exiting/disappeared endpoint the existing request allocation is reused for FDCLOSE, including allocation failure conditions. This does not qualify the sealed AMD64 page-table file mapping lifecycle or the existing fdref allocation path. Neither native file mmap nor end-to-end installation is accepted.

### CI140 handoff and static-stack qualification

CI140 (53277257139, 829e68be) failed the installer file mmap stage in
both IPC profiles. Independent development BIOS/EFI media and the
ordinary RAM-root login/archive guest passed; the installer MFS
comparison passed while mmap failed, so it remains unqualified.
The initial VM boot panic and module rejection in the later test
output belong to the already-required negative firmware fixtures, not
an ordinary boot regression. Native RS still returns ENOTSUP after its
detached service stage; RTC and devmand remain dependent on legitimate
service admission. Neither job reported the former GNU-stack linker,
VM cache heuristic or EFI-path warnings.

The existing static application program-header check is now shared
with linked service executables and the RAM-root staging loop. It
requires at least two LOAD segments, no interpreter/dynamic segment,
no writable executable LOAD and exactly one RW (non-executable)
GNU_STACK header. The kernel and firmware retain their own loader
policies. Host tests use real ELF32 and ELF64 ordinary static objects,
and reject missing or duplicate stack receipts as text only.
No service image permissions, runtime admission or install gates are
changed by this build qualification.

### SATA stage 1: independent initial read and host attachment

CI #153 at ecb6b852 passed both IPC56 and IPC120 native file mmap and
the installer RAM-image MFS fixture. Its ordinary service startup still
reports a completed detached release followed by ENOTSUP (-86); it
does not show an available AHCI disk. The native scratch probe now has
an explicit `--check-only` mode for the exact initial disposable 16 MiB
image. It opens read-only, checks the whole-device capacity and every
initial byte, closes successfully, and reports MINIX_AHCI_INITIAL_READ_OK.
It never writes or flushes. Existing write/flush and persisted-read
tests retain their distinct success markers; no one receipt substitutes
for another. Open, device type and geometry ioctl diagnostics are
separate. Host and guest-adapter fixtures passed normal and UBSan,
including unchanged bytes and mandatory failure when the drive is absent
or geometry cannot be read. They are not actual guest SATA tests.

An explicit AMD64_BIOS_SATA_SCRATCH=yes BIOS RAM-root test creates a
private regular scratch image, attaches a QEMU ICH9 AHCI controller
and disk, and verifies all host image bytes after QEMU stops. It
requires the existing authenticated real-kernel path. It neither accepts
a caller-selected disk nor changes guest service authorization. Successful
host attachment or RAM-root authentication alone does not establish
guest AHCI activation, writes, flush or installation.

The actual native IPC56 BIOS trial with this disk attached completed
successfully (authenticated bootqa, ARCHIVEQA_FILE_MMAP_OK and
ARCHIVEQA_INSTALL_MFS_OK). The entire disposable host disk remained
unchanged after QEMU stopped. The same guest reported the native RS
transaction stopping with -86 and devmand could not open /sys/events.
The virtual hardware attachment is therefore independent of the still
unfinished service startup. Native device-event service preparation
builds the actual devman source and libvtreefs in addition to the prior
PCI, AHCI and ACPI links, without adding any of them to the boot
service plan or changing service admission.

Independent host-native SDK56 and SDK120 full service-link runs both
exited zero. They verified actual ELF64 DEVMan (four units, ten
libvtreefs units) as well as ACPI, PCI and AHCI, no strong undefined
imports and the existing executable segment checks. Each profile has a
separate four-image artifact with SHA-256 manifest. The existing runcom
produces and verifies this artifact separately from its boot service
plan, and attaches the private SATA fixture to its existing installer
BIOS run rather than adding another boot. The artifacts must still be
integrated into an authorized service lifecycle before claiming guest
storage I/O.

### Separate storage-only root (stage 1 follow-up)

Attempting to add the four storage binaries to the existing installer
fixture produced a completely checked 9,326,592-byte MFS image, but
native MEMORY admission correctly rejected 2,325 ELF/stack plus 64 heap
pages against its existing 2,304-page limit. Do not increase that limit
or remove existing installer test inputs. Instead,
X86_STORAGE_LINK_STAGING=yes with the existing authenticated login
configuration, X86_STORAGE_LINK=yes, a separate storage link export,
and X86_ARCHIVE_GUEST_CHECK=no constructs a distinct storage-only root.
No service is started automatically. The ordinary archive and installer
profiles remain unchanged. Exact ELF/loadable bytes are checked after
stripping, fixed SHA-256 file inventory and IPC profile must match, and
the independent MFS checker expects all four files at their exact
service paths. The actual host normal/UBSan layout regression preserves
the archive and installer 24-block reserve and the ordinary storage
root's 16-block reserve, including independent substitution checks.
Native boot of the distinct storage-only root is a separate gate.

The actual separate storage-only IPC56 root is 8,892,416 bytes. With
all four checked service executables staged, MEMORY admission uses
2,219 payload pages plus 64 heap pages (limit 2,304), and the complete
twelve-image boot needs 5,067 of the existing 5,376 reserved pages.
Its native BIOS QEMU trial with the disposable SATA controller/disk
attached reached authenticated bootqa and finished successfully; the
entire host scratch disk was unchanged. The ordinary service
transaction still reported -86: this verifies storage root packaging,
not activation of the staged executable services.

The independently built IPC120 storage-only root also completed actual
native BIOS login with the same private QEMU SATA attachment and
unchanged host image (exit zero). Its MFS is 8,912,896 bytes, MEMORY
uses 2,235 payload plus 64 heap pages (2,299 of 2,304), and the complete
boot uses 5,193 of 5,376 reserved pages. The remaining five MEMORY
pages are not sufficient for indiscriminately adding more programs.
Both profile images preserve the original limits and do not claim
service activation.

### Native RS service preparation through PM

CI #155 qualified both IPC profiles and the separate storage-image
layout. Native service start still stopped at release-only ENOTSUP.
The detached RS image now prepares its complete pinned region inventory
from the actual independently walked root. Its logical heap break may
be unaligned; the checked reserve starts at the aligned data end.
The temporary VM metadata is never inserted into the process table.
All metadata is cleared before discarding the detached payload; the
existing release count is returned only after full cleanup.

PM uses one exact RS caller and dynamic-slot selection policy for the
existing native service-fork path and preflight; reserved boot slots
are never selected for a native dynamic service. i386 remains
unchanged. A distinct native PM validation opcode mediates the RS
image check in a single synchronous request, selecting an observed
unused dynamic slot and forwarding the descriptor grant to VM. The
read grants still target only VM. PM never reads the ELF or stack,
reserves the slot, allocates a PID, publishes an endpoint or changes
privileges. VM verifies the exact PM source, RS grant identity and
unused dynamic slot. Unexpected success remains an error; the reply
contains only a no-endpoint marker and a bounded release count. The
old direct release-only validation opcode does not gain any authority.

Actual source-extracted PM/RS/VM ordinary tests, normal and UBSan,
and i386/AMD64 architecture and IPC source regressions passed. The
actual IPC56 native BIOS storage-only QEMU boot verified the mediated
image check, all 186 region pages prepared and released, UID1001
authentication and unchanged private SATA host image. The native
service transaction still deliberately returns ENOTSUP: independent
kernel admission and actual service activation are not yet established.

The independently staged IPC120 service image also passed the actual
authenticated BIOS QEMU storage-only boot with the new PM-mediated
receipt: 194 region pages prepared and all 194 released, -86 preserved.
The complete boot uses 5,199 of the existing 5,376 reserved pages.
The disposable host SATA image remained unchanged. The IPC56 boot used
5,075 of 5,376 pages. Both are release-only service-image transactions,
not a native service activation result.
