# Native AMD64 file-backed mmap: prerequisites and qualification

Baseline: CI [#127](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53194125403)
on 345051450ccaa9e4208f2f607c804453b1ff417a. Both IPC56 and IPC120
reached login, but reported `ARCHIVEQA_FILE_MMAP_FAILED_IO_WRITE` before
the mmap call and `ARCHIVEQA_CAUSE_INSTALL_MFS_CMP_READ_REFERENCE` after
the successful streaming image comparison. This does not establish a
file-mmap root cause for cmp.

This change prepares the existing common VM/VFS path, rather than copying
file contents to anonymous memory:

* Preserve file-descriptor ownership across mapping duplication and final
  release. Reserve the close request before adopting a descriptor; reclaim
  unused lookups and maintain FIFO ordering of FDIO and FDCLOSE. Reject
  unreadable descriptors before deduplication.
* Reject invalid file offsets and unsafe preallocation; roll back metadata
  when a file reference cannot be acquired. Preserve full native fault
  addresses in the kernel/VM message, leaving the i386 field unchanged.
  Ignore non-kernel fault messages.
* Track genuine nested MFS cache recycling and RAM-disk writes during
  scoped filesystem I/O. Permit reuse of a cache-only physical frame in
  the bounded MFS arena, without a second live mapping. Roll back failed
  cache regions. The kernel's existing unique-frame and grant checks remain
  authoritative.

The native sealed-root file mmap path remains explicitly unsupported.
These changes do not activate user page-fault delivery. The AMD64 trap
entry must preserve the complete saved user context, transition to a
blocked page-fault state with a kernel-origin message, and resume only
after VM completes the fault. Unresolvable faults require the production
PM signal lifecycle. Sealed-root leaf publication and retirement must
account for shared read-only cache references and private COW frames;
the current unique-frame inventory is not sufficient. Fork, exec, exit
and unmap must preserve exact region and frame ownership, including
lazy/unpopulated regions and rollback. Writable MAP_SHARED remains
separate and must not be enabled without writeback/coherence.

Host tests: `test_vm_vfs_request_state.sh` (both message widths, normal
and UBSan, and actual fault-field layout), `test_amd64_mfs_grant_direction.sh`.
These are not a substitute for the native `test_amd64_file_mmap.c`
QEMU execution. Qualify IPC56 and IPC120 with the actual test file,
read-only maps, nonzero offsets, close-before-access, private writes,
fork/exec/exit, unmap, invalid inputs and resource cleanup. Keep i386
regression coverage. The complete MFS image/cmp/fsck and SATA installation
remain independent acceptance gates. Do not merge to master/stable
before full installation and repeated disk boot.

## Explicit ownership accounting after CI #128

CI [#128](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53196755619)
reached the real re-executed login shell in both IPC profiles. The installer
reported `ARCHIVEQA_INSTALL_MFS_OK` and the file mapping then failed at
`ARCHIVEQA_FILE_MMAP_FAILED_SHARED`. The MFS result and failed mmap are
separate gates; neither indicates a qualified SATA install.

The common VM now distinguishes mapped-region references from the single
cache-owner reference when testing an inventory. Repeated page accounting
observations no longer mutate the measured number of mappings; a cache-only
page cannot be mistaken for an exclusive mapped page. Native pinned/anonymous
inventory validation still requires exclusive ownership. COW continues to
allocate private anonymous backing without stealing a file cache reference;
cache removal and mapping removal can occur in either order. The internal
reference counter is widened and increments cannot silently wrap.

`test_vm_file_page_ownership.sh` executes production physical-block, cache and
COW routines with ordinary private host allocator/physical-copy fixtures:
32 lifecycles in each of the ordinary and UBSan builds. The ordinary file
mmap acceptance test additionally maps two views of the same file page,
leaves one view initially untouched across close/fork and confirms that it
survives unmap of the other view. Host contract and current queue/MFS checks
pass. The four changed VM translation units compiled for i386 IPC56 and
AMD64 IPC56/120 (12 host-model target ELF objects); region.c also compiled
with its optional sanity checks enabled in a disposable copy for all three.
These are not native page-fault or SATA acceptance. The sealed-root file
mapping gate is unchanged: kernel leaf lifetime and independent retirement
proofs, fault delivery, lazy-region duplication and file mapping teardown
must be completed together before native activation; writable MAP_SHARED
also requires a separate coherent writeback contract.

## Ordinary file I/O completion and cancellation

The existing VM file-read continuation must observe the VFS result before
retrying a page fault. A failed ordinary read goes through the existing
signal/fault-completion path; an exiting process is not remapped. Memory
requests retain the full target endpoint rather than a slot pointer, and
the requester and target are resolved again before a callback continues.
An empty range touches no pages. Nonempty ranges use the existing checked
page-alignment helper on both address widths. The common kernel memory
reply keeps the existing VM admission, blocked-request and deliver-message
checks; if a target has exited after an ordinary read completed, the
waiting live requester receives the normal EFAULT result, never success
based on the former target slot. No new kernel mapping command is added.

`test_vm_file_io_completion.sh` exercises the actual callback bodies and
common kernel reply block with ordinary isolated host fixtures: 256 VM
and 128 kernel completion cases in each normal and UBSan build. This is
not a live kernel fault or a native mapping. The two changed production
translation units compiled to actual target ELF32 IPC56 and ELF64
IPC56/120 host-model objects. The established native common VM/VFS
request queue and cache/COW regressions also pass. The native trap
entry still cannot deliver resumable file page faults, and the sealed-root
mapping restriction is not removed. Queue cancellation before initial
kernel-to-VM dispatch and native root retirement require their own
lifecycle verification before enabling file-backed native mappings.

The VM/VFS FIFO now cancels an unsent lookup or file read if its original
endpoint has retired or is exiting. A never-issued lookup has no duplicate
to close. A cancelled read completes its existing callback with EFAULT so a
still-live requester can finish normally. Reserved descriptor closes remain
in FIFO order even after the owning endpoint exits; in-flight requests keep
their normal reply and ownership path. Callback-enqueued work is appended
without recursive dispatch. There is no new allocation for cancellation.
The host queue regression covers both exit states, unrelated live reads,
reserved close order, callback-enqueued work and empty final allocations
in both message widths with normal and UBSan builds; the old queue fails
the new ordinary lifecycle check. The actual vfs.c compiles into ELF32
IPC56 and ELF64 IPC56/120 objects. This does not yet deliver native faults,
retire native shared leaves or activate sealed-root file mappings.

## Native data-fault delivery and completion

The AMD64 data page fault entry now preserves all general registers and
normalizes the hardware PC/CS/flags/SP/SS frame separately from the vector
and error words. Only already admitted, PM-supervised dynamic user data
faults reach this path; the existing fatal path remains for supervisor or
other unqualified exceptions. Capture switches back to the pinned kernel
root and saves the real extended context before putting the exact process
into the existing page-fault blocked state. The kernel publishes a
VM_PAGEFAULT message using FROM_KERNEL, not a user IPC command. VM cannot
resume a blocked instruction on an absent or insufficiently writable leaf:
completion uses the existing effective kernel root walk and exact endpoint
and root receipt. A failed completion keeps the process blocked until the
kernel queues the existing PM-managed SIGSEGV. PM's existing signal manager
calls remain scoped to PM and its owned pending signals, and the extra
stop cases require the actual recorded failed fault. Exit discards the
exact receipt. No new map command, root authority or file mapping admission
was added. Other architectures retain their previous completion ABI.

The local native-frame and real publication/completion body regression
passes 160 ordinary lifecycles in each of the normal and UBSan builds.
The common callback model passes 256 legacy and 288 native cases in each
build, including normal failure after the kernel rejects a completion.
The real kernel process-initialization/VMCTL integration fixture also
links and passes, with a trap if unexpected signal delivery is invoked
in that non-running fixture. Actual target ELF32/ELF64 host-model builds
cover the changed VM and kernel units in IPC56/120; the native assembly
imports the real dispatcher. The existing runcom now runs these controls.
This is not yet a live native fault-resume receipt. The file-backed mapping
admission remains closed pending shared leaf ownership, COW and lazy
fork/exec/unmap integration; the next CI must verify the real boot and
existing file mapping acceptance without relaxing any gate.

## Independent native MFS cache pins

Native frame ownership now records an independent cache pin in addition to
the exclusive live mapping bit. The initial VM may pin only a frame already
mapped by the admitted root MFS in its bounded anonymous/heap region, while
MFS is awaiting VM. The kernel checks the actual writable, non-executable
leaf. Unmapping the MFS leaf leaves the cache pin in place, and the same
single cache-only frame may later be remapped into MFS's anonymous arena.
Other allocation, clearing, private root binding and retirement paths cannot
reclaim a pinned frame. Cache eviction removes the pin before returning
the frame to VM's allocator, and failed cache publication removes the pin
and restores the previous memory type.

The host regression exercises 64 ordinary cache lifecycles in each of
the normal and UBSan builds. The existing grant/cache, INIT and predecessor
retirement fixtures are adapted to the independent pin and continue to
pass. Actual changed VM/kernel units compile as ELF32 (legacy) and ELF64
(IPC56/120). This does not yet verify native MFS cache recycling in QEMU,
nor enable shared user mappings, COW or file-backed mmap in sealed roots.
