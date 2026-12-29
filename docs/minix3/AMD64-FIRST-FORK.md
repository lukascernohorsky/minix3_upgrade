# Native AMD64 first fork candidate

[Česky](AMD64-FIRST-FORK.cs.md)

The normal early INIT fork uses an eager private copy of the parent's
mapped pages. VM prepares a detached tree and independently owned
region metadata, then submits a bounded manifest tied to PM's current
fork request. The kernel checks the copied page identities, permissions,
complete parent inventory, stack and IPC reply buffer. It constructs and
validates a separate inactive root before invoking the existing kernel
fork handler under VM's normal SYS_FORK authorization.

The child retains normal user privileges and the copied CPU/FPU/TLS
context. PM, VFS and SCHED must complete their usual fork transaction;
the kernel does not make the child runnable directly. The qualification
requires separate code, stack and IPC reply frames, a distinct root,
successful VFS fork, positive parent PID, zero child reply and a real
subsequent IPC request from the child. The previous detached-clone
diagnostic remains separately selectable.

This is an isolated AMD64 development candidate, not an installed
system or a completed general fork/exec implementation. Recursive
fork, COW, dynamic region changes, full exec, exit/reaping and frame
reuse remain outside this milestone. i386 and the qualified stable
branch are unchanged. Static kernel, service and firmware links are
not proof of guest execution; require the dedicated QEMU workflow.

## Parent wait bookkeeping prerequisite

The shared PM code now keeps exit status and signal status as unsigned
bytes. This preserves the conventional wait status word for all normal
8-bit exit values and the signal/core flag, without changing the PM
process-table layout. Immediate `wait4()` lookup and deferred matching
use the same PID/group predicate. In particular, `waitpid(0)` selects the
caller's original process group even when that group is 1, rather than
becoming a wait for any child. `waitpid(-1)` still selects any eligible
child. No caller/parent/tracer authorization or kernel/VM teardown rule
is changed.

The host-model production support test now compiles and executes the real
PM `do_wait4()` and `wait_test()` code against ordinary in-memory child
records, for both IPC payload profiles. It observes reply status,
nonblocking and deferred selection, one-time accounting, and preservation
of the PM slot while VFS cleanup is pending. Actual signal delivery,
rusage copying, kernel and VM calls are unavailable in this test fixture.
The real PM executable is separately linked and checked for unresolved
imports as before. This qualifies the bookkeeping prerequisite, not
native process teardown, reaping through real IPC, frame reclamation,
repeated fork/exec, interactive shell, full boot, or the i386 release.

Local validation also passed the ordinary bookkeeping test under UBSan
for IPC56 and IPC120. A target-layout comparison of the old and new PM
record size and key field offsets was byte-identical for ELF32/IPC56,
ELF64/IPC56 and ELF64/IPC120. The shared `forkexit.c`, `signal.c` and
`trace.c` units compiled as actual ELF32 objects; no full i386 CI was run.

## Process CPU accounting prerequisite

The shared PM resource-usage conversion multiplies ticks in a 64-bit
intermediate before dividing by the system clock frequency. This avoids
truncating the existing 32-bit MINIX clock counter during conversion; at
100 Hz the original calculation was wrong after about 43 seconds.
The existing clock counter ABI, PM permissions and IPC remain unchanged.

The production support test compiles the actual PM utility object for
both IPC profiles and checks zero, fractional, boundary and long
process CPU times with a host-provided clock frequency. It does not
exercise kernel time collection, cross-process rusage delivery or
native guest teardown. Ordinary VFS grant data transfer and shell
startup remain separate, unqualified milestones.

Local host-model checks passed the corrected object under UBSan for
both payload profiles; the same regression failed the original
conversion at the 4295-tick case. The changed PM utility also compiled
as ELF32, without starting an i386 CI run.

## First-phase exit bookkeeping prerequisite

PM now obtains the departing process's process-group identity from that
process, rather than the current message caller. This preserves the
existing process-group-leader hangup rule when the ordinary PM signal
handling path initiates exit on behalf of a process in a different group.
Own-process exit, non-leader handling and authorization are unchanged.

The production support gate uses real `do_exit()`, `exit_proc()` and `tell_vfs()`
objects in a host-model fixture. Eight ordinary cases cover direct and
indirect exit, group leaders and other members, and processes already
stopped or requiring a stop. The test observes the ordering of time
collection, stop request, VM exit announcement, construction of the VFS
exit message and parent notification. It checks retained exit/signal status and PM state while
VFS cleanup is outstanding, reparenting a child to INIT, and the proper
hangup recipient. Service boundaries are recorded in memory, not executed;
there is no actual kernel stop, VM teardown, signal delivery, VFS cleanup
or guest IPC. The fixture refuses to execute a kernel slot clear or copy
user data. Native exit/reap and memory reclamation remain pending.

Local validation passed all eight cases under UBSan with both IPC
profiles and compiled the shared `forkexit.c` as an ELF32 object. No
full i386 CI was run.

Ordinary fork retains the parent's signal mask and dispositions, but not its
pending signals or active alarm timer. PM now clears the child's pending
signal sets and initializes the child-slot timer after copying the parent.
The linked PM host fixture checks sixteen successive ordinary fork cases
with pending signals and active/inactive timers, including isolation of the
parent's timer chain and preservation of its accounting. It uses actual PM
fork bookkeeping and recorded VM/VFS boundaries; it does not prove guest
timer delivery, actual resource reclamation, complete startup or login.

VM's common fork preparation now clears historical resident-page accounting,
fault counts and the inherited boot-module record before copying regions.
If page-table allocation or region copying fails, no kernel fork takes
place and the original unused VM slot is restored, retaining the legacy
persistent page-directory storage after partial-table cleanup. The actual
VM fork/AVL host fixture checks 32 ordinary allocation-failure cases in
the common and existing restricted native INIT fork paths, including a
slot whose root storage is not yet available for a new allocation. It does not
publish a kernel process or simulate successful VM access. Native active
root reclamation, repeated fork/exec of ordinary AMD64 processes and
full login remain separate guest-runtime qualification requirements.

## Ordinary MFS file I/O accounting

The shared MFS file request path now bounds reads by the actual
remaining file length before block and read-ahead calculations. A
zero-length operation cannot extend the inode or modify its timestamps;
write growth is checked before subtracting unsigned request lengths
from the filesystem capacity. Existing read-only and grant checks are
unchanged.

The production support fixture compiles the actual MFS read/write
routine and actual fsdriver local-buffer helpers. A local in-memory
cache supplies an ordinary two-block file; checks cover block
boundaries, short reads at EOF, a sparse hole, zero-length operations,
normal writes and a write exceeding the file limit. Both IPC profiles
passed normal and UBSan fixtures, and the original code failed the
zero-length write accounting check. The changed source also compiled
as ELF32, without an i386 CI run. This does not qualify cross-process
grant transfer, real disk access, /etc/rc reading in the guest,
interactive console, or the end-to-end installation.
