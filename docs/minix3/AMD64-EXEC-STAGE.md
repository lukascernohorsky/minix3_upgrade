# Native AMD64 static exec staging

[Česky](AMD64-EXEC-STAGE.cs.md)

The first fork candidate is extended with the inherited, independently
copied initial heap reserve and request-scoped signal action and exec
input transfers. VFS retains normal pathname and execute-permission
checks, then grants read-only access to the exact static executable file
and the already copied caller frame. The native VM loader validates the
64-bit ELF, argument/environment vector, ps_strings, static auxiliary
area and memory bounds before allocating an entirely detached image.
Code is RX, readonly data is R/NX, data and stack are RW/NX. Short reads,
invalid frames and failed allocations are errors, never partial success.

The dedicated exec-stage profile requires the actual child IPC request,
VFS forwarding, VM stage and returned ENOTSUP, with the old kernel root
still admitted and unchanged. VM releases the staged pages; this is
**not** successful execve. A later milestone must retain the validated
image, atomically replace the old root, preserve process identity and
valid credentials, close the requested descriptors through VFS,
complete the PM exec transaction and begin real shell execution.
Set-ID and dynamic linker cases are not qualified by this stage.

The older host fixtures link the real fork handler only when needed;
focused boot tests keep their original assertions and do not simulate
a successful guest execution.

The next candidate also adds an internal, inactive-root replacement
primitive. It validates expected old root identity and a disjoint new
root's complete manifest before publishing metadata, preserving process
registers and inhibit flags. Host tests prove rejection leaves the old
root intact and successful replacement exposes independent new leaves;
no active process or CPU root is switched by that unit test. The actual
VFS stat/read wrappers now use direct grants for VFS-owned pinned buffers,
without changing foreign-buffer grant ownership or retry behavior.

## Candidate for the first real exec

The new exec-commit profile retains the staged VM image and its validated
region metadata, then performs the ordinary PM newexec credential and
process-name transaction. VFS closes close-on-exec descriptors only
after VM has committed a new kernel-owned root. The kernel accepts the
new pages only from the actual VM-owned writable/NX alias retirement
receipts during the authenticated VFS stage, validates the complete
replacement manifest, and publishes it while the child remains blocked.
Only the normal PM SYS_EXEC can install the expected PC/SP/ps_strings
and release the inhibit flags. The previous root and pages are
quarantined in this first-transition profile, so repeatable exec and
exit/reap reclamation are not yet qualified.

The test compares the final entry address with the actual staged
/bin/sh ELF, requires VFS/PM/VM transaction evidence and a subsequent
real ring-3 kernel entry under the new root. This is stronger than the
detached staging test, which remains independently selectable. Until
QEMU succeeds, local links and host root tests are not runtime evidence.

## Runtime evidence and the next distinct checkpoint

[CI #99](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52380206865)
and [CI #100](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52381180150)
validated the first actual shell entry and ring-3 kernel gate with IPC56
and IPC120, respectively, on commit
`9e8ce7a3a29f86b9a6c8631844367b409d3a8fe2`.

The opt-in runcom trial (`AMD64_TRANSFER_INIT_RUNCOM_CHECK=yes` with
the real exec-commit profile) retains all the earlier checkpoints and
continues the real shell beyond its first kernel gate. It requires the
actual VFS read-only open request for `/etc/rc`, a successful returned
descriptor, a correlated read request and a positive read reply of more
than four bytes, bounded by the requested count. The initial four-byte
ELF magic check alone is not sufficient. The observer follows ordinary
descriptor duplication and conservatively drops ambiguous associations.
It does not change system call handling, permissions or file data.
A missing checkpoint remains a failed trial, with bounded diagnostic
VFS operation and return codes; no password or file contents are logged.

This new checkpoint is not evidence that the shell parsed or completed
the startup script, that a login works, or that a native AMD64 release
can be built or installed. Those remain separate milestones.

## Base page size during native shell startup

[CI #101](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52386141414)
reached the real shell kernel gate again, but before any runcom file
request a four-byte MIB copy returned an error. The inherited allocator
initialized its shift by searching for the unchecked result of
`getpagesize()`; a failed or non-power-of-two result could not terminate
that search normally. Native AMD64 MINIX has a fixed base page size
defined by its public `machine/vmparam.h`. Its `getpagesize()` now uses
that contract directly (4096 bytes), not a boot-time service query.
Other architectures retain their original sysctl interface. The
allocator also returns ENOMEM on an invalid page-size query before
initialization, preserving retry and posix_memalign's errno and result
pointer. This does not change MIB permissions or other sysctl behavior.
The host checks execute the real pure AMD64 helper and the renamed real
allocator with five failed/invalid queries; no target system calls are
simulated as successful. The next actual runcom CI must establish whether
this is sufficient to proceed to startup script reads.

## Private anonymous memory for the admitted static user image

[CI #102](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52395269587)
verified the page helper and allocator regression, and the actual shell
advanced to VFS_READLINK and VFS_WRITE. It did not open /etc/rc and later
aborted. The sealed VM root previously exposed eager anonymous mmap only
to the original boot-service slots; ordinary user mmap was not supported.

This candidate admits ordinary anonymous private RW/NX page allocation
for the exact already-admitted native exec root, after normal exec
completion. VM uses its standard anonymous region allocator, the recorded
current endpoint/root and a separate bounded user arena. Kernel mapping
and retirement preserve the existing trusted VM caller, blocked-target,
frame ownership and root checks, with no change to the original
boot-service permission or other-system-call rules. Fixed, file-backed,
shared and third-party mappings remain unsupported in this initial
native user-root path. The retired old image remains quarantined.
This is not a general dynamic-root lifetime implementation.

The runcom trial now records a bounded sequence of the actual shell's
VM and PM request/result codes and verifies the user/write/NX mapping
of each returned page before accepting an anonymous mmap checkpoint.
No addresses or file contents are logged. The existing actual read
checkpoint must still succeed, independently; a successful mmap alone
does not establish shell script execution, login, or full release.

### Native VFS descriptor ownership checkpoint

The bootstrap service build previously applied the system errno convention
to the public libmthread objects as well as VFS. The library Makefile
uses the user-domain convention: positive error returns. VFS uses
negative system errno constants and checks `-EDEADLK` for ownership.
Build libmthread without the system definitions, keeping the VFS
assertion and actual mutex semantics unchanged. The production-link gate
now executes real mutex and queue objects with a VFS-domain host consumer
covering successful acquire/release, self-owned and other-owned trylock,
and ownership checks (not a guest scheduler test).

An independent opt-in firmware checkpoint
`AMD64_TRANSFER_INIT_RUNCOM_CLOSE_CHECK=yes` additionally requires
`AMD64_TRANSFER_INIT_RUNCOM_CHECK=yes`. It observes the actual shell
open of `/etc/rc`, a correlated read reply (which need not succeed), an
actual successful duplicate, and an actual successful close of the
original descriptor. It retains all earlier boot prerequisites.
The regular runcom-read checkpoint still requires a successful data read;
this separate descriptor checkpoint does not certify data delivery, rc
execution, login or a complete release. The native grant-copy path
for ordinary file reads still requires real VM-backed fault and
grant semantics; the descriptor change does not relax them.

### Native regular-file read grant (next runcom step)

The AMD64 boot dispatcher admits the ordinary VFS/MFS read transaction
only for the matching blocked user read request and the currently issued
root MFS file-read grant. It retains the common kernel call mask and
grant verifier, exact endpoint generations and access direction, checks
the requested subrange and all source/destination pages, and preserves
the common fail-fast grant-fault notification. No indirect grants,
unrelated peer copies, or on-demand VM fault resolution are introduced.
The existing direct-grant path and i386 ABI are unchanged.

The runcom data checkpoint now requires both a positive bounded read
reply and the fixed `#!/bin/sh\n` prefix in the real shell's destination
buffer. The build-only firmware path compiles the new observation;
the separate close-only checkpoint remains a descriptor test. This is
a candidate for the native QEMU test, not yet evidence of actual file
transfer, complete rc execution, console I/O or login. Full VM fault
delivery and other normal grant operations still need qualification.

### Repeated native exec and retirement

The early UP native path uses two alternating kernel-owned root slots for
each ordinary process. The VM stages a complete replacement and enumerates
all predecessor pages, including private anonymous allocations. At
commit, the kernel compares that inventory to its independently walked
live root; any mismatch or other pre-publication failure leaves the old
root authoritative. The existing VFS/PM provenance and permission checks
are unchanged. No caller-supplied root address or new memory-access
operation is accepted.

Only successful final PM SYS_EXEC, with the exact inhibited process,
new root and register frame, retires the old kernel reservation and
clears its owned-frame bits. The shared public page is excluded. The VM
keeps the old construction metadata until its existing exact current-root
and page-readiness checks prove finalization, then reaps on subsequent VM
traffic or exit. Pinned image pages and ordinary anonymous allocations
have separate release owners. Both inventories are validated before
release; a missing proof leaves the predecessor quarantined. No more
than one predecessor can remain per process.

PM stages name and frame metadata without changing effective/saved IDs,
taint state or the old frame before publication. A normal failed VFS exec
returns with the original metadata; a failed/ambiguous VM abort is
fail-closed rather than resuming an uncertain image. After irreversible
publication an invariant failure is fatal, not an unsafe rollback.
Credential-changing set-ID and other unsupported exec modes remain rejected.

The new host fixtures exercise real retirement/reap code with inert
owned roots, invalid inventories, failed/duplicate finalization, both
slot directions, private anonymous versus pinned owners, and PM metadata
abort/success. An opt-in `AMD64_RUNCOM_PHASE=reexec` extends the existing
getty qualification: the isolated console receives only a fixed test
username, and the kernel must observe the real login ELF enter CPL3 on
the same process endpoint with a different validated root. No password
is supplied; this is not authentication or a release/install test.

### Same-identity marked executable (getty to login)

The native static path does not implement credential transitions. An executable
marked set-ID whose requested IDs already match the caller is eligible only
after VFS checks the real and effective IDs and PM independently checks all
real, effective and saved IDs and absence of tracing. No VFS credential update
is requested. PM records the marked case before commit, preserves the old
identity and taint on failure, and sets TAINTED only on successful publication.
Any ID mismatch or malformed marker is rejected; dynamic executables and
scripts remain outside this path. This is not support for elevating an
unprivileged process. The actual getty-to-login runtime gate remains mandatory.

### Ordinary authenticated-shell qualification

Runcom CI #38 (commit `01c62590a1d4b881af4f575ba0c5293c0999fce6`)
passed both IPC payloads, demonstrating actual getty → login root
replacement in CPL3, without authenticating. The stronger opt-in
`AMD64_RUNCOM_PHASE=auth` retains every previous gate. It generates a
fresh bcrypt verifier and a private, exclusive test credential for the
existing unprivileged `bootqa` account in the disposable MFS only. It
sends the credential at the actual Password prompt through the isolated
QEMU console, suppresses all raw serial logging after that point, and
requires both the exact login → shell kernel checkpoint (same endpoint,
new root, actual shell entry) and the ordinary `id -u` output `1001`.
The host records a separate exclusive result file only after observing
that output from the interactive console. No default password, automatic
login, authentication exception, privileged credential or installed
system account is added. A failing authentication or missing shell
checkpoint fails closed. Installation and reboot remain separate gates.

The VM retirement fixture now uses distinct independent inert live,
retired and staged records and page identities. It checks that failure
of the *second* exit inventory preflight cannot release the first image
or mutate either record; retry with valid inventories consumes each
owner once, and repeated cleanup releases nothing. It also executes the
actual `pt_abort_native_exec` coordination: a refused acknowledgement
leaves the staged image and unrelated records unchanged, a confirmed
abort discards only the staged image once, and stale or repeat calls
remain failures. The ordinary and UBSan host-only fixtures pass. This
adds rollback/ownership evidence for the existing transaction; service
admission and device access checks are not changed, and this is not
proof of dynamic AHCI service activation or installation.
