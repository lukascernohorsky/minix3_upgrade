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

## Installing one private page for a native data fault

The existing private anonymous map operation can service the exact page of
a delivered, still waiting native absent data fault, without treating the
fault as an ordinary receive-from-VM request. Only an admitted dynamic
post-exec ordinary user in its bounded anonymous arena can use this path.
The kernel retains the existing initial-VM caller, endpoint/root identity,
physical frame availability, and RW/NX leaf checks. The fault receipt does
not authorize a protection-fault replacement, a cache alias, an unmap, or
more than one page. Success still requires the separate existing completion
check before the process can resume.

The production entry and mapping bodies are exercised in the host model
with ordinary read/write faults, delivery through the queued IPC path,
subsequent synchronous unmap, and page-table allocation failure. There are
64 added lifecycles in each of the normal and UBSan builds. The actual
native kernel units build and partially link in IPC56 and IPC120.
This does not yet prove fault-resume on hardware/QEMU.

### Next file-cache lifecycle qualification

Keep the existing eager anonymous mmap and sealed-root file mmap gate
until the following prerequisites are implemented and qualified together:

* Represent virtual region topology independently of resident leaves.
  The current native region inventory requires every anonymous page to
  be resident, while native fork reconstructs child metadata from copied
  leaves. Preserve lazy holes and region type/flags, split offsets, file
  descriptor references and limits in a detached child transaction.
  A hole does not own a physical frame; resident-leaf accounting must
  still exactly match the kernel snapshot. Keep the parent and its
  published root unchanged when allocating the child fails.
* Distinguish MFS's writable cache mapping, the independent cache pin,
  shared read-only user leaf references, and a private writable COW
  frame. Retire a leaf reference only after the actual root no longer
  owns that leaf; a cache-only or still-shared frame remains unavailable
  to private allocation. The initial shared path must not make any
  writable or executable user cache alias. Track each root's resident
  leaves independently; a detached or exiting root cannot authorize a
  new mapping.
* Preserve the file region's adopted fdref and file offset through
  asynchronous FDIO, fork, split and unmap. A failed I/O or disappearing
  endpoint cannot publish a leaf. Define cache invalidation and EOF
  handling before admitting partial pages or file shrink; one-use and
  partial pages must not be exposed as reusable shared cache leaves.
* Qualify shared RO and private COW as distinct cases. COW must prepare
  a fresh private page before replacing a resident file leaf, preserve
  the original on failure, and retire only that mapping's reference.
  Fork, exec, exit and munmap must handle all three kinds of leaf plus
  lazy holes; the last owner must release exactly once.
* Run normal host tests for repeated file map/read/unmap, mapping before
  and after fork, child/parent exit order, private write isolation,
  normal allocation or I/O failure and retained data after cache
  eviction. Then run the unchanged actual file mmap acceptance probe
  on both IPC configurations before advancing to AHCI/SATA installation.

No file mmap success is claimed until these live-system checks pass.

## Preserving region topology during native fork preparation

An ordinary native fork now copies its source region boundaries rather
than reconstructing a child by grouping contiguous equally protected
pages. In particular two adjacent private anonymous allocations remain
separate regions after fork. The copied anonymous origin is recorded
explicitly with a native fork provenance flag and survives subsequent
fork and retirement inventory. Its physical owner is still the detached
construction tree, so this metadata marker does not make the child
region mutable, permit a fault on an absent page, or change which
allocator frees a copied frame. Source regions and frame references are
validated before constructing any child metadata, and failure discards
only the new metadata while the existing clone rollback retains
responsibility for all detached payload frames.

The host regression runs the actual metadata preparation and inventory
bodies for three regions, including adjacent equal-protection
anonymous allocations, a repeated fork and retirement inventory.
All 16 ordinary metadata allocation failure stages roll back to the
original child accounting and leave the parent unchanged, in both
normal and UBSan builds. The actual region code builds in ELF32 and
the region/pagetable units compile and partially link in both native
IPC profiles. No QEMU run is claimed for this step.

The current clone still requires all source pages to be resident.
Changing the anonymous provenance into real ordinary ownership
requires transferring copied anonymous leaves from the private
construction tree to the normal region allocator in a rollback-safe
detached transaction, followed by qualifying kernel/VM fork-child
map and unmap handling. Only then can absent region slots be copied as
holes and lazily populated. This step does not introduce a lazy
anonymous mapping or a new file-backed mapping.

## Transferring copied anonymous pages to the ordinary fork child

The staged anonymous provenance from the preceding step is now consumed
before an ordinary fork commit. For each copied anonymous page, VM first
removes its leaf from the detached construction tree, then assigns that
one physical frame to the child's ordinary anonymous region reference.
The frame remains allocated throughout. The kernel still receives the
complete copied-page manifest and independently checks it against its
parent snapshot and copy receipts. The retained VM construction inventory
contains only the still-pinned frames.

A failed transfer retains the untransferred leaf and its frame owner.
Rollback of child regions releases only already transferred anonymous
frames, and the retained construction inventory separately releases
exactly its own frames. After successful transfer the region type and
flags become ordinary anonymous metadata. The admitted ordinary fork
child can now use its bounded private anonymous map/unmap lifetime,
including the exact data-fault receipt path. VM and kernel require the
recorded live fork root and exact endpoint; kernel retains the ordinary
user privilege, PM signal manager and existing per-operation checks.
Fork again, exec replacement and exit use the same combined pinned/anon
inventory and physical retirement discipline as an exec root.

In the host test, ordinary detached mapping failure at each of four
transfer stages and a successful transfer all release five copied frames
exactly once, in normal and UBSan builds. The existing 16 metadata
allocation failure stages, repeated fork and retirement model pass;
the native page-fault fixture now exercises both exec and fork images.
Actual modified region, page-table and kernel units compile for the native
IPC56/120 profiles, and the legacy region unit compiles as ELF32.
The native VM units also partially link with the new transfer functions.

This step does not enable lazy anonymous mmap or file-backed mmap.
Before allowing lazy regions, preserve holes throughout native
inventories/fork, ensure an unsuccessful fault cannot retain an
unpublished allocated page, and account for synchronous kernel copies
to and from an otherwise valid missing page. The shared read-only file
cache and subsequent writeback remain separate milestones. Actual QEMU
boot, fault and file-mmap qualification remain required.

## Sparse anonymous inventory and publication rollback

An ordinary dynamic anonymous region can now retain NULL page slots in
its metadata inventory without claiming a resident physical frame.
The live inventory checks that each such slot has no effective mapping;
the detached retirement inventory counts only actual reference records.
Fork preserves region boundaries and empty slots (including a completely
empty region) and transfers only copied resident anonymous frames.
INIT and boot-service anonymous regions remain fully resident.

The common anonymous page-fault allocator now avoids allocating an unused
physical frame when an already resident page does not require COW. For a
native sealed ordinary private anonymous region, the resident memory-check
path confirms the actual writable mapping instead of allocating or
re-publishing it. Failed allocation drops the temporary metadata; failed
publication checks that the leaf remains absent before returning its
backing frame and metadata. No uncertain ownership is recycled.

The host regression exercises 32 sparse inventory/fork/retirement
lifecycles and 32 anonymous allocation/publication/rollback/retry cycles
with UBSan and without it. Actual region and anonymous allocator units
compile for ELF32 and ELF64 (IPC56/120). The existing topology, owner
transfer, retirement, file ownership and page-fault fixtures also pass.

Public lazy mmap remains disabled. The native dispatcher currently
rejects deferred kernel-call resume, and existing PM/VFS/TTY/MFS copy
admission and transient grant scope require the mapped pages before the
copy. A scoped transaction for a valid kernel copy request and exact
revalidation on resume is still required; an absent page must not be
treated as a successful copy or as unrestricted mapping permission.
No shared file mapping or writeback is enabled by this step.

## Kernel memory-request retirement before and during VM delivery

CI [#133](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53223760268)
on df9d1574c2c7d37b5eea241a4f40d0aa4f3fdcc2 failed both jobs, but
at different gates. IPC56 reached the archive and installer RAM-root
checks, reporting `ARCHIVEQA_FILE_MMAP_FAILED_SHARED` and
`ARCHIVEQA_INSTALL_MFS_OK`. IPC120 stopped before guest execution of
the expanded archive root: MEMORY required 2241 ELF/stack plus 64 heap
pages against the existing 2304-page service manifest.

A pending kernel memory check now starts with an empty result. Only a
request actually detached from the kernel queue for delivery to VM
has VMSUSPEND as its result. Before applying the IPC filter, the
kernel checks the full target endpoint and its live endpoint state;
a retired target is removed from the queue and completed with EFAULT
for the original requester. Unrelated requests retain their filter
and ordering semantics. Replies to requests not yet delivered or
already completed are rejected without changing their state. Once a
request is detached or cancelled, no stale queue link is retained.
An issued check may still report a normal error for a target that
retired before completion. VM also checks the exact requester's
and target's lifetime before beginning a memory check or continuing
a file read; no new mapping is attempted on behalf of an exiting
requester. Existing endpoint admission, IPC filtering and kernel-call
authorization remain in force.

The extended `test_vm_file_io_completion.sh` exercises the real
queue, suspend, cleanup, and reply bodies in 32 lifecycle rounds per
legacy/native build, both normal and UBSan. The VM side runs 448
legacy and 480 native callback/initial-dispatch cases in each build,
including ordinary file I/O failure and requester/target retirement.
FIFO/VFS, file-cache/COW ownership, native data-fault, fork topology,
and exec retirement host regressions also pass locally. The four modified
production units compile into ELF32 IPC56 and ELF64 IPC56/120 objects
against separately staged target headers (12 objects, host GCC model).
The common and native kernel core partial link and the VM/libsys/libexec
relocatable link also pass in both native profiles. These are host fixtures, not a native deferred kernel-call resume. The sealed
root mmap and lazy allocation admission gates remain unchanged.

To address the independent IPC120 build-size failure without raising
the 2304-page manifest, full qualification RAM roots now stage a
stripped MFS service copy, matching the other staged services.
The original separate boot module is untouched, and the 24 free MFS
blocks, 64-page service heap, disjoint archive/installer tools and
aggregate loader cap remain unchanged. A new host C checker proves
identical ELF64 program headers and segment bytes except for the
non-runtime ELF section-table fields; normal and UBSan tests accept
an ordinary stripped executable and reject altered or truncated
runtime segments. The actual host-linked MFS service in each native
profile shrinks from 144408 to 117488 bytes (36 to 29 MFS data blocks)
with identical validated load geometry and contents. The expanded
boot images themselves still require qualification in CI. No SATA or mmap success is claimed.

## Transactional private page replacement and retry

CI [#134](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53225521719)
(258d599702d56f897f6989ec86805c45735f52c7) removes the IPC120
archive capacity blocker: both IPC56 and IPC120 execute the expanded
archive tests and reach the independent installer RAM-root checks.
Both still report `ARCHIVEQA_FILE_MMAP_FAILED_SHARED` and
`ARCHIVEQA_INSTALL_MFS_OK (mmap failed; installer not qualified)`;
there is no qualified installer or native shared file mapping.

The ordinary VM COW path now copies into an independent candidate,
clears a private file's partial tail before publication, and preserves
the old region reference until the new single leaf is successfully
installed. Allocation, physical-copy, tail-clear and page-table
failures discard only the candidate; a resident predecessor remains
owned. A completed COW reports its internal publication to `map_pf`,
which does not attempt a second leaf update. An absent anonymous or
file-backed publication is unwound only after checking that its leaf
is absent. One-use file-cache records are discarded before COW can
perform allocations that evict their metadata; the mapping retains its
own physical reference. The existing anonymous shared-region path
keeps the placeholder until its source page has actually resolved, so
source allocation failure does not unwind a dangling pointer.

The host ownership fixture combines actual `map_pf`, physical-block,
COW and cache bodies with a controlled file-fault adapter, and runs 32
cycles of six distinct failure stages (allocation of frame, block and
staging metadata, copy, tail clear, leaf publication), successful
replacement and independent cache/mapping retirement. The actual
anonymous shared-fault body is exercised through 32 source-allocation
failures, including an already reserved nonresident source slot.
Both normal and UBSan runs pass, as do the ordinary anonymous
publication and native data-fault host tests. Production VM units
`pb`, `region`, `mem_file`, `mem_anon` and `mem_shared` compile against
staged ELF32 IPC56 and ELF64 IPC56/120 headers. No target execution is
implied by these host tests. The native kernel's restricted sealed-root
mapping still refuses a present leaf replacement and user cache alias;
its authorized multi-leaf ownership and exact resumable kernel-copy
transaction are prerequisites for opening the native mmap gates.

## Cache request wire bounds and Clang qualification

Candidate cross-toolchain [#30](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53223760341)
on df9d1574 failed in the real Clang build: `mem_cache.c` compared its
8-bit IPC page field to 1024 under `-Werror`. The server now checks the
same 1024-page arena cap in widened page units without changing
endpoint or cache ownership checks. The shared libsys map/set/forget
encoder now rejects nonpositive, unaligned and over-255-page sizes
before assigning the 8-bit wire field. No IPC layout or kernel cap
changes; formerly 257 pages could silently become a one-page request.
The host fixture uses the actual IPC structure declaration and encoder
and observes every valid page count (1–255) for all three commands and
30 malformed requests with no IPC, normally and under UBSan. Both
actual changed units compile for ELF32 IPC56 and ELF64 IPC56/120 with
`-Wtype-limits -Werror` under the host GCC model. A subsequent actual
Clang cross-toolchain qualification is still required.
The candidate workflow now also watches these two exact source paths,
so the repaired cache ABI is requalified by its actual cross compiler.

## Independently counted native cache aliases

The actual cross-toolchain [#31](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53227696735)
passed on 8ca515b2d3f92d1f730e210c5d1e8971f2a068ab. On the same commit,
runcom [#136](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53227696796)
executed the native archive qualification in both IPC profiles but still
failed at `ARCHIVEQA_FILE_MMAP_FAILED_SHARED`. The MFS RAM-root check
passed; the installer remained unqualified.

The native kernel now has an independent count of read-only user
leaves per physical frame, alongside its exclusive leaf and MFS cache
pin bits. The new VM-only single-page operation installs a real USER,
read-only, NX leaf in an admitted ordinary dynamic process's bounded
user arena. It requires a pinned MFS frame and either an existing
synchronous VM receive or the exact delivered absent user read fault
for the target endpoint and root. Present leaves, unpinned frames,
write faults, counter overflow and allocation errors are rejected
without publishing a reference. The native sealed-root VM writer
additionally requires a live mapped-file region, descriptor reference,
matching cache-backed physical block and no partial-tail clear request.
The ordinary unmap path and complete exec/exit root retirement now
account for every read-only alias, including multiple leaves of the
same frame in a root. They preserve the independent MFS/cache owners
and other readers; a frame is available again only after all three
kinds of ownership are gone. The counter table costs 2 MiB of kernel
BSS for the existing 4 GiB physical allocation limit; counts cannot
wrap. No IPC structure layout or i386 path changes.

Local normal and UBSan fixtures exercise actual kernel publication and
retirement bodies with controlled page-table operations: 32 alias
map/unmap lifecycles including two aliases and batched removal,
32 root retirements with surviving readers/cache owners, and 64
independent role lifecycles including counter saturation. Existing
private publication and saved-fault completion cases pass. Actual
production kernel and VM units also compile and relocatably link in
separate ELF64 IPC56 and IPC120 host-GCC build roots. These local
checks do not prove target execution or a complete native `MAP_SHARED`.
The actual cross-toolchain/QEMU qualification remains necessary.

Public sealed-root file mmap admission is deliberately still closed.
The new kernel operation does not itself establish file identity,
coherent MFS cache reuse, repeat resident reads, file-region fork,
private copy/replacement, EOF/truncation or dirty writeback; exact
resumption of deferred kernel memory operations is also outstanding.
These are required before opening the public file mapping and SATA
installation gates. No clean SATA installation or disk-only reboot
has been demonstrated by this change.

## Runcom #137: independent EFI fixture link and resident cache verification

Runcom [#137](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53269979156)
on c09de3cc868e4faf231548ddc8fac48473ddcf21 failed in both IPC
profiles. Native login, UID, RAM-file and archive home checks passed;
`ARCHIVEQA_FILE_MMAP_FAILED_SHARED` and the unqualified installer MFS
marker remain. Both jobs separately failed to link the isolated EFI
boot-only VM fixture: `pt_writemap` references `mem_type_cache` and
`mem_type_mappedfile`, whereas this fixture has no filesystem or file
regions. The first missing symbol already occurred in runcom #136.
The fixture now defines distinct identity-only memory types with no
callbacks or backing memory; production links still use the actual
`mem_cache.c` and `mem_file.c` definitions. No guest checks are removed.
The existing `AMD64_TRANSFER_BUILD_ONLY=yes` path reproduced the linker
failure locally in both profiles before the fix and now successfully
links the real firmware-test kernel, VM and EFI application. This is
not a QEMU result.

The native RO/NX cache-leaf writer also now first verifies an existing
exact user leaf against the admitted kernel root, physical address,
protection and nonzero reader count. Verification does not mutate a
page table, create a reference, or require a new page-fault receipt.
This supports repeated resident reads, including after the independent
cache pin is retired. A genuinely absent leaf still requires a pinned
VM cache block and the original authenticated publication operation;
wrong backing or protections cannot trigger overwrite. Local normal
and UBSan tests exercise repeated verification, absent/wrong-frame,
wrong-permission, wrong-caller and stale-root rejection, and identity
after independent unpin. New file mappings remain gated pending actual
coherence, fork/COW, deferred kernel operation resume and full
qualification. No SATA installation success is claimed.

## Runcom #138: build diagnostics and VM statistics

Runcom [#138](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53272092880)
on 730e021e87f0851e3c0ab26febd4fbe43d73f818 completed with failure
in both IPC profiles. The independent firmware fixture now links and
runs its expected negative controls; OVMF reaches the real development
ISO RAM-root login prompt. The archive test still fails at
`ARCHIVEQA_FILE_MMAP_FAILED_SHARED`; MFS alone is not installer
qualification. The invalid-entry VM panic and missing-module rejection
are deliberate existing negative controls, not production boot panics.

* Add empty, non-executable GNU-stack metadata to the production MINIX
  x86 assembler sources and generated MFS RAM-disk ELF object. This
  addresses the reported missing-note and propagated executable-stack
  linker diagnostics at their inputs, not by suppressing warnings or
  overriding the linker stack policy. The i386 instructions and ABI
  are unchanged. The actual assembly-source and RAM-disk check passed
  locally for both staged SDK profiles (24 ELF32 and 23 ELF64 assembler
  inputs each, unchanged RAM-disk data, default linked RW/NX stack).
* MFS/PFS repeatedly reported failure obtaining VM statistics and
  selected 1024 buffers. Native VM_INFO now returns the real five
  aggregate counters inline within the existing message envelope,
  avoiding a cross-address-space copy to the filesystem. The existing
  VM_INFO authorization and endpoint validation remain in force; the
  legacy pointer request and i386 ABI are unchanged. Both IPC widths
  passed host fixtures of the actual call bodies with and without
  UBSan, including failed/malformed replies, invalid endpoint and
  nonzero request padding. If the filesystem fallback is still
  necessary, its diagnostic now includes the returned VM error.
  Actual ELF32 and ELF64 VM-statistics and filesystem-cache C units
  compiled in both staged SDKs; the ordinary production VM support
  link gate and architecture/string-manifest checks passed locally.
  The original logs did not identify that error; target confirmation
  of the inline path and cache sizing is required.
* The development ISO now exposes the same EFI application and loader
  modules in the ISO filesystem as in its embedded ESP, addressing
  xorriso's missing EFI/BOOT tree warning. Image creation checks
  extracted file hashes as well as exact embedded FAT16 readback.
  The shell syntax passes locally; this environment lacks xorriso and
  QEMU, so actual ISO construction and firmware boot of the changed
  image require CI. The medium remains development RAM-root only.

The actual RS dynamic service transaction still stops at ENOTSUP
(-86); the RTC fallback date, devmand block script failure, missing
/sys/events and absent RNG device are not treated as cosmetic
warnings. They require authorized service publication and device
lifecycle completion. Neither those refusals nor the native file
mmap or SATA installation gate have been removed.

## Runcom #139: positional demand I/O and cache publication errors

Runcom [#139](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53274010511)
at 87a723b3b50b6afe6a14a3d4407afbbc4eecadca failed in both IPC56
and IPC120 at `ARCHIVEQA_FILE_MMAP_FAILED_SHARED`. MFS passed; the
installer status was 2. Independent BIOS transfer, real BIOS kernel,
EFI and development USB/ISO checks returned 0. OVMF booted the
development media to the RAM-root login and shell (UID 1001).
The previous VM-statistics and EFI ISO layout diagnostics are absent,
and media checksums match. There remained seven GNU-stack linker
diagnostics per profile (including the derived getty libc prefix).
This is not a SATA installation.

* VM's FDIO request now peeks at its explicit offset under a single
  filp lock, without seeking or changing the open file description
  shared by dup/fork/VM. The VFS checks the read mode, file type and
  representable offset/count; block devices retain their existing
  serialization. PEEK replies reporting no bytes or an impossible
  overcount now return an error, and valid short tails are allowed.
* Actual LMFS/MFS and ext2 demand peeks propagate failed buffer
  allocation, disk reads, and cache publication rather than reporting
  success or panicking in those paths. Normal MFS demand reads also
  propagate errors. Ordinary cache buffers with failed publication
  retain retry state; one-shot holes are explicitly zeroed and retired.
  The generic FS driver does not publish an absent EOF page, validates
  the returned byte count and initializes a valid partial-page tail.
* Remaining reported stack-note input sources (setjmp/sigsetjmp,
  floor and both memcmp variants) carry non-executable metadata,
  without changing instructions or forcing the linker policy.
  Local assembly tests pass for 30 ELF32 and 28 ELF64 inputs each
  in both staged SDK profiles.

Local evidence: 32 lifecycles per mode for each of the new VFS
positional peek, LMFS publication and generic FS-driver peek host
fixtures (normal and UBSan). The actual MFS read/write fixture covers
EOF, holes, allocation/read/publication errors and retry; normal and
ASan/UBSan runs passed in both staged profiles (local LeakSanitizer
disabled because ptrace prevents it from running; CI settings
unchanged). All eight changed production C units in VFS, MFS, ext2,
LMFS and the FS driver compile as ELF32 and ELF64 in both SDKs with
`-Wformat -Werror`. The real VM production support link gate passed
in both profiles using the host-model build. The host file-mmap
contract includes an unchanged descriptor offset after mapped reads.
These are local compile/link and fixture results, not a native boot
of the new revision. Shared-cache reattachment/coherence with live
readers, file mapping fork/COW and authorized deferred kernel-copy
resume remain prerequisites; the public mmap and installation gates
stay closed. RS ENOTSUP and its dependent device warnings remain.

## Prefix unmap metadata commit

An ordinary prefix removal from a file region must keep its file offset
unchanged until all corresponding page-table leaves have been detached.
The low-shrink callbacks for anonymous, cache and file memory are now
infallible metadata commits run after successful detachment, before the
old references are dropped. Unsupported prefix shrinking still returns
before modifying anything. An isolated host fixture executes the exact
production removal and file-offset callback with local region records,
including a failed detachment and a retained resident or lazy page.
The ordinary file mmap contract additionally maps two pages, reads only
the first, closes the original descriptor, unmaps the prefix, and then
compares the retained page to its original file offset before releasing
it. Both host normal and UBSan fixtures pass. The actual common VM
objects compile for ELF32 and ELF64 with both staged IPC header profiles.
This change does not enable public native mmap; shared-cache coherence,
fork/COW and retirement remain separate prerequisites. Native boot and
the installer acceptance gate must still be verified.

## Retired image metadata census

A retired exec image retains its region and file references until the
existing retirement path releases them. The diagnostic metadata census
now traverses both ordinary in-use process records and valid retired
images; it does not count the unpublished native exec staging record.
The predecessor becomes visible to this census only after transferring
the active process record. During teardown, its remaining regions
continue to be counted until they are removed, even after root detachment.
The VM file-reference census and physical-block mapping counts use this
same read-only image enumeration. The existing live PTE diagnostic and
map printing never operate on retired images. The normal cache owner
remains one additional reference, independent of the mapping list.
An isolated host fixture using the actual census and release function
bodies passed 128 ordinary lifecycles in each of normal and UBSan modes,
covering both release orders, cached and uncached ownership, a stable
empty mapping slot, one final reserved file close, and no retired live
PTE check. No kernel behavior, public native file mmap gate or ownership
exclusivity check is changed. Actual native qualification remains pending.


### CI #141: exact installer file-mapping diagnosis

CI #141 failed both IPC56 and IPC120 at the same ordinary
`ARCHIVEQA_FILE_MMAP_FAILED_SHARED` receipt. Both booted development ISO
and USB to login, completed the archive fixture and checked the static
service stack policy. The independent MFS test passed. The old first
shared stage combined a failed `mmap()` call and a content comparison;
it did not preserve the errno. Static inspection shows that sealed
native user roots deliberately admit only the existing anonymous
mapping path, so a supported file-map lifecycle is still a prerequisite.

The installer probe now records a fixed phase before each ordinary
call or access, including distinct shared-call, shared-read, private,
close, fork, exec, COW and unmap phases. It records a positive numeric
errno immediately when a syscall actually fails, separate from a
content mismatch; a child exit status is recorded independently. An
interrupted read can retain the last phase without inventing an errno.
The host retains only whole-line allowlisted phases and canonical
bounded numbers after the existing failed-mmap receipt; unrelated
serial text is not retained and a failure can never become success.
Ordinary host mapping and a controlled unavailable-API return are
tested, including the actual shell classifier and console receipt
path. This is diagnostic only; production admission is unchanged.

## CI #142 and typed borrowed file metadata inventory

[CI #142](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53284711312)
confirmed for both IPC56 and IPC120 that the ordinary read-only shared
file map is refused at `SHARED_CALL` with errno 86 (`ENOTSUP`), before
the first access. MFS passed independently; the installer is not
qualified. The separate candidate cross-toolchain run #35 passed.

The native VM now has a distinct metadata-only inventory for ordinary
read-only file-region slots. A resident observation carries the file,
offset and physical-block identity; a stable hole retains only the file
and offset. Existing reader references remain observable after the
independent cache owner has been released. The ordinary native
fork/exec/exit exclusive-frame preflight obtains a validated borrowed
slot count before its existing exclusive inventory. A resident block's
other file aliases are compared by device, inode and file offset rather
than descriptor or pointer identity. Any file slot still makes this
preflight return ENOTSUP; the public mmap gate, ownership checks and
kernel authorization are unchanged. Metadata pointers are valid only
during the serialized observation.

The existing fork-topology fixture tests actual borrowed-inventory and
exclusive-preflight functions over ordinary live and retired views,
a stable hole, a distinct offset, equivalent independently retained
descriptors, and retained views after cache-owner removal. All 64
observations and the unchanged 32 sparse anonymous lifecycles, 16
allocation rollback stages and five mixed owner transactions passed
in normal and UBSan host runs. Kernel leaf identity, coherent cache
reattachment, fork/COW and deferred kernel I/O still require separate
qualification. No native mmap or SATA installation success is claimed.

## Canonical cache replacement and MFS writer reattachment

Native MFS reserves a replacement cache node before removing the old
canonical device/offset record. Allocation may evict cache-only entries,
so the original key is looked up again after reservation. A record
retained by file readers is not replaced or relabelled; a refused lookup
reports EBUSY rather than an absent block. The ordinary candidate
rollback leaves its predecessor independently owned. The status-preserving
libsys wrapper allows native LMFS to avoid allocating a duplicate read
or overwrite buffer when the canonical record is still retained.
A device-only NO_READ probe cannot reattach a reader-held block; an
ordinary cache-only probe still discards its temporary mapping and uses
a fresh overwrite buffer. Legacy callers retain the prior interface.

For an exact matching inode/offset and ordinary live read-only file
references, VM can now request restoration of the single MFS writer.
This is a distinct, VM-only kernel transition with the existing admitted
MFS root, waiting IPC, bounded cache arena, absent destination and
independent pin checks. It additionally requires a nonzero counted
reader set and no existing writer. The cache-only operation and private
anonymous operation retain their respective rules. Reattachment leaves
existing RO/NX aliases untouched. An ineligible or failed reattachment
reports EBUSY rather than allowing a second backing to become canonical.

Actual source host fixtures pass 32 canonical-cache and 32 kernel
writer-reattachment lifecycles in each normal and UBSan mode. The normal
LMFS fixtures pass in legacy and native configurations, including the
native retained-reader status. Actual VM cache, region, libsys and LMFS
objects compile as ELF32/ELF64 against both staged IPC header profiles;
the changed native kernel and VM page-table units compile as ELF64.
This is an implementation of the distinct cache writer transition,
not public file mapping admission. Actual native execution and complete
fork/COW, deferred I/O, file invalidation, authorized driver lifecycle
and SATA installation qualification remain necessary.

## Exact private file COW and live borrowed-leaf verification

A resident private file page begins as a read-only/NX cache reference.
On its ordinary delivered user write-protection fault, the VM prepares
an independent copied candidate without modifying the predecessor.
The native kernel now has a distinct one-page COW transaction, separate
from the ordinary missing-page operation. It verifies the admitted
ordinary user's exact current root, delivered write fault and VA,
exact old RO/NX frame and counted reader, and availability of the
new owned frame. The leaf replacement is atomic; only after success
is the new private RW/NX frame marked owned and the old leaf's reader
reference retired. Other reader aliases, the filesystem writer and
the independent cache pin are left intact. A failure leaves the
predecessor and candidate ownership unchanged. The VM's existing
transaction then commits its private reference or releases the
unpublished copied candidate. Deferred kernel memory operations still
need their separate resume protocol. Public file mmap admission is
not changed.

Before ordinary native fork/exec preflight, VM also verifies its typed
borrowed inventory against the original admitted root using existing
exact read-only verification, or an absent-leaf check for stable holes.
It clears temporary metadata pointers after the serialized check.
The exclusive inventory still refuses file slots: a durable receipt
must connect live observation with exact root retirement before old
borrowed references can be freed. This change does not query detached
roots or consume their references.

The actual source kernel transaction fixture passes 32 ordinary COW
cycles in normal and UBSan modes, including a failed replacement due
to resource pressure, the subsequent private replacement, preserved
peer/MFS references and final unmap. The existing topology fixture
passes 64 ordinary borrowed observations with exact live verification.
Local kernel and VM ELF64 COW units compiled against both installed
IPC56/120 header profiles. These are local tests and compilation, not
native QEMU mmap or SATA installation qualification.

### Typed predecessor observation before native exec

The bounded scalar predecessor inventory distinguishes construction-owned
pages, ordinary private anonymous pages, private file COW pages, borrowed
resident file pages and file holes. A file hole retains the file identity
and offset; it owns no frame. Anonymous holes still consume no owned leaf.
The ordinary exec path compares the exclusive scalar projection with the
existing independently verified kernel transaction input. With file slots,
the live verifier checks the admitted root, borrowed read-only leaf identities,
private COW access and absent holes without treating access checks as a proof
of physical identity. No borrowed slot is omitted to qualify the old exclusive
transaction. The normal and UBSan source fixtures compare 64 active and retired
metadata lifecycles without releasing ownership. The scalar inventory is not a
kernel retirement receipt; durable independent retirement, actual fork and exit
lifecycle, and native mmap admission and SATA qualification remain open.

The kernel independently classifies the predecessor's owned and borrowed
leaves from its own frame roles and keeps the bounded one-byte-per-leaf
journal alongside its exact VA/PA/protection receipt across ordinary exec.
Final exec rechecks that journal before retiring the root, and SYS_CLEAR
uses the same immediate typed preflight and release. The legacy exclusive
exec request still refuses borrowed roles before publication. Filesystem
identity (device, inode and offset) belongs to VM/VFS/MFS, not the kernel.
The host source retirement fixture verifies 32 mixed ordinary lifecycles
with an independent cache owner and peer reader preserved; no new user
mapping admission or SATA qualification is implied.

A process-shared bounded VM journal reserves the exact scalar predecessor
records before the existing exclusive exec commit. It uses four times the
leaf inventory capacity in aggregate, not a full inventory per process.
The ordinary allocation-failure path leaves the original image unchanged;
failed commit releases its reservation. Both normal reap and exit compare
retained endpoint, old root and every scalar field before freeing the
predecessor, and release the journal only after the existing retirement
checks and actual release. The current model tests 64 reserve/rollback/reuse
lifecycles and independent interleaved records, plus normal capacity
exhaustion and reuse; the ELF64 pagetable object adds roughly 254 KiB BSS.
The explicit completed kernel receipt and full file-backed fork/exec/exit
transaction still require qualification before changing admission.

The owned-only exec bind now includes the exact previous root, a monotone
transaction identifier and expected leaf roles. The kernel still checks
its own snapshot and independent role journal before publication.
A bounded per-slot scalar completion receipt survives final SYS_EXEC and
a later SYS_CLEAR; the trusted VM verifies both root identities, exact
endpoint generation, transaction and resident role counts. The active
reaper acknowledges only after releasing the checked predecessor;
on exit, VM checks both receipts before releasing either image and
acknowledges the completed exec first, then the exit receipt. Neither
receipt allows memory access or mapping. The old owned-only inventory
and file mmap gate are unchanged. Actual source host fixtures exercise
normal check/ack and 32 ordinary exits with an outstanding completed
exec predecessor, including the VM journal and release ordering, in
normal and UBSan modes. Native QEMU file mmap and SATA remain unqualified.

The native exec transaction now has an image-specific VFS callback barrier.
Before staging it requires no pending FDLOOKUP/FDIO for the exact endpoint;
while the barrier is held, no new such request for that endpoint can be
queued. The synchronous native ordinary fork checks the same quiescence
condition. All stage failures and confirmed aborts release the barrier
after rollback; successful exec releases it only after the new image and
retained predecessor metadata are published. Other endpoints and reserved
FDCLOSEs retain FIFO order. A busy target gets an ordinary error rather
than waiting in VM while VFS may be waiting on VM. Exit still relies on
the existing exact endpoint/VMF_EXITING callback checks and reserved
descriptor-close FIFO, without a new fallible VM_WILLEXIT operation.
The actual queue/fdref fixture passes 64 normal transition cycles in
each 64/128-byte host IPC model, normal and UBSan, including queued and
active read/lookup work, callback completion, unrelated reads and closes.
The actual abort coordination fixture preserves the barrier while kernel
abort completion is pending and releases it after staged cleanup.
No public native file mmap gate or fork mapping authority is extended.

### Cache attachment under metadata pressure (after CI 150)

CI 150 on `5c7dadd2ca4ea4e4c337ad5b08356b5c3b555978` reached the
native BIOS/UEFI boot, UID 1001 login and RAM archive checks in both
IPC56 and IPC120. Both guests reported `ARCHIVEQA_FILE_MMAP_FAILED_SHARED`,
`ARCHIVEQA_FILE_MMAP_STAGE_SHARED_CALL` and `ARCHIVEQA_FILE_MMAP_ERRNO_86`
(ENOTSUP); this is rejection at the mmap call, not a successful lazy fault.
The host-side contract PASS is not a native mmap or SATA-installation receipt.

Both VM file prefill and filesystem cache attachment now reserve physical
region metadata before relying on a cached page pointer. Slab allocation
may reclaim a cache-only block, including its cache record. Prefill treats
its first lookup as a hint and looks up the backing again after allocation;
a vanished or one-shot entry remains nonresident. Filesystem attachment
reserves an empty slot before lookup and unwinds the region if that slot
cannot be allocated or the leaf cannot be published. Native LMFS may fall
back to a fresh buffer only for a genuine miss or an unsupported cache
service, not for ENOMEM, EIO or another failed attachment. This prevents
allocation failure from masquerading as absence of canonical backing.

Local host tests execute the production metadata, eviction, mapping and
LMFS status paths with stubbed page-table boundaries: 32 lifecycles per
case, both plain and UBSan, including either slab allocation evicting the
hit, allocation failure, leaf publication failure, one-shot entries,
canonical reader retention and ordinary fresh-buffer fallback. The prior
COW/shared-source rollback and cache IPC width regressions are retained.
The four changed production C units compile with GCC into ELF32/ELF64
objects under the separate IPC56 and IPC120 staged SDKs; the x86 build and
IPC host regression script passes. This is local object/test coverage,
not a full LLVM build or QEMU run. No native file-map admission, RS gate,
SATA root or clean-install qualification is changed by this patch.
The expanded ownership fixture also passes AddressSanitizer (including
combined UBSan); LeakSanitizer is disabled because the host is traced.
The fixture independently checks balanced allocation/reference counters.

### Exact file-page continuation and cloned COW type (after CI 151)

[CI 151](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/53306314323)
on `f61760a72fd4c5315249d2db498915b1e9173413` completed both profiles
with BIOS transfer, real BIOS kernel, EFI, development USB and ISO status
0. The independent installer-only status was 2 in both cases. Both guests
reported `ARCHIVEQA_FILE_MMAP_FAILED_SHARED`,
`ARCHIVEQA_FILE_MMAP_STAGE_SHARED_CALL`, `ARCHIVEQA_FILE_MMAP_ERRNO_86`
and `ARCHIVEQA_INSTALL_MFS_OK`; the file-mapping admission still returns
ENOTSUP. The separate corrupted/missing VM ELF firmware tests intentionally
require a panic or module rejection; those messages are not evidence of
an unexpected development-media boot failure.

A successful FDIO reply may no longer continue against a different region
at the same virtual address. The existing endpoint and image-transition
checks remain in force; the callback also records the non-reused region
ID, VM descriptor and absolute file offset of the exact byte/page, then
checks them and the required write permission again before retrying. No
region or fdref pointer survives an asynchronous request. If the region
was replaced, unmapped, lost its backing or permission, the callback
completes the original fault or memory check with an error. A prefix
unmap preserving the exact backing of a retained page still permits
completion. A later page that suspends records its own file identity.
The internal 32-bit region ID is unsigned, reserves zero and fails
allocation on exhaustion instead of reusing an identity. Its wire width
and the existing VFS queue allocation bound are unchanged.

The common region-copy path now copies each physical reference's actual
memory type, rather than the region's default type. In particular a
private file page that has already become anonymous after COW keeps that
role in a common fork; the file descriptor remains attached to the
region separately. The source and copied page remain COW-shared until
one reference is detached. This does not activate the separate native
borrowed-leaf fork transaction.

Local plain and UBSan host tests execute the actual callback logic with
928 legacy and 960 native cases per build, including replaced region,
changed descriptor/offset/permissions, removed backing, retained prefix,
and sequential asynchronous pages. They also check ID exhaustion. The
actual common copy and ownership fixture checks 32 mixed file/COW clone
lifecycles per build, including candidate and page-reference allocation
failure and independent descriptor/data reference retirement. The existing
VFS FIFO, cache, prefix unmap, native fork topology, native page fault and
x86 build/IPC checks pass locally; target source units compile to ELF32
and ELF64 under separate IPC56 and IPC120 staged headers with GCC.
Native kernel-call suspension/resume, public file mmap admission,
shared writeback and SATA qualification are not enabled by these changes.

## Shared read mode and private COW

The common file region now retains its explicit shared/read-only mode
through region copying and splitting. The mapped-file fault routine may
replace borrowed file backing with private anonymous data only for a
private mapping; writable shared mapping and shared tail clearing remain
unsupported. A failed asynchronous file read releases an empty page slot
without discarding resident data or the open file reference.

The host ownership fixture uses the actual mapped-file fault routine for
two views of the same cache page, reads both, performs private COW, changes
the private byte, and verifies that the shared view still contains the
original byte. It also copies the shared region and checks its mode and
file-reference lifetime. These ordinary 32-cycle runs pass with and without
UBSan in both host models. Changed production units compile as ELF32
IPC56 and ELF64 IPC56/120 objects. This is common VM correctness, not a
successful native mmap or SATA installation; the sealed-root admission
restriction and independent native lifecycle qualification remain in force.

A file region's private executable zero-tail marker belongs to its original
last page. Successful suffix removal now clears that marker after the page
table detachment, before the removed references are released; prefix removal
still advances the backing offset with the original tail intact. A failed
detachment makes neither metadata change. The common mapping entry rejects
tail lengths outside that final page before modifying a region. Ordinary
split/close tests verify two child offsets, the original tail only in the
right child, preservation of read-only shared mode, and final descriptor
reference retirement. Actual prefix/suffix tests cover 64 cycles each with
and without UBSan, and the complete 32-unit VM links in both IPC profiles.
The native sealed-root file admission gate remains unchanged.

Separately adopted exec file references may legitimately retain multiple
VM descriptors of the same inode. The descriptor lookup now searches for
an exact already-owned descriptor before selecting an inode-level reusable
reference; only a genuinely new duplicate remains the lookup owner's close
responsibility. The ordinary queue fixture checks both retained descriptors,
exact reuse, deduplication and independent final closes in 32 cycles for
both host IPC widths, normal and UBSan. No writable-sharing permission or
new native map command is introduced.

The preceding region-lifecycle candidate (before this final descriptor
change) passed an actual local IPC56 QEMU BIOS and EFI authenticated boot,
including the real shell as UID 1001 and BIOS RAM file readback/cleanup.
This was an authenticated RAM-root regression only: native file mmap,
installer-only qualification and SATA disk restart were not run in that
regression and remain separate requirements.
The same actual BIOS and EFI IPC56 authenticated boot regression then
passed with the exact-descriptor change included; the complete IPC120
VM executable also linked. No file-mapping admission was changed or tested
in these RAM-root runtime checks.

## Native file-leaf publication and retirement checks

The existing native cache-leaf publication operation now additionally
requires the matching current file-cache entry for a new leaf: exact
file identity, offset, cache reference and native pin. Reverification of
an already published leaf still uses the independent kernel verifier and
does not require the cache to remain present. Before removing a native
file range, VM checks each existing borrowed leaf through that verifier,
confirms absent holes, and distinguishes private COW ownership. A failed
preflight leaves both metadata and the physical references untouched; the
existing kernel map and retirement operations and their admission checks
remain unchanged. The ordinary host fixture covers both source acquisition
and cache retirement, live borrowed reference verification, holes and
private COW, 32 cycles in each normal and UBSan build. This does not yet
activate file mappings in sealed roots: complete fork/exec/exit retirement
must be qualified separately before changing the file mapping gate.

The native retirement receipt accounting now derives its totals from the
typed predecessor journal. A resident borrowed file leaf counts as a
reference, not as an owned frame; a lazy file hole is not resident. The
kernel independently derives owned and borrowed counts from its validated
physical-leaf roles at exec preparation and completion, and checks equality
with the recorded receipt. The existing refusal of borrowed predecessors
at exec admission is retained. Ordinary host fixtures exercise both count
models, including two borrowed views of one cached page and a lazy hole;
normal and UBSan pass. Both real NBMake kernel IPC builds link without
unresolved imports. The boot-only fixture explicitly cannot supply a cache
entry, so its independent link covers the new dependencies without
pretending to enable file mapping. Full typed fork/exec/exit admission and
actual guest file mmap are still unqualified.
The current native preflight and typed receipt candidate passed the actual
local QEMU IPC56 production BIOS and EFI authenticated RAM-root regression
with the rebuilt kernel and VM, including a real UID 1001 shell. This
verifies the existing admitted runtime path only; no native file mapping
was enabled during the regression.

## Typed handoff across fork, exec and exit (local qualification)

The native lifecycle now has a typed predecessor projection for exec,
with exact resident roles checked independently by the kernel, a detached
fork that inherits clean file regions and only copies private COW payloads,
and an exact kernel-owned cleared-root journal for exit. The latter must
match the VM's resident VA/physical/protection/role inventory before release
and again before the kernel permits slot reuse. Borrowed file references are
not private frames to be freed. A bounded journal allocation failure occurs
before root retirement. No change to the compact or extended IPC wire
message size is required.

The ordinary local fixtures exercise mixed private and shared file regions,
lazy child slots, descriptor references, COW ownership transfer, typed
predecessor/exit receipt comparison and independent kernel copy planning.
A separate build-only selector `X86_VM_FILE_MMAP_TRIAL=yes` enables the
actual bounded ordinary native file mapping path for local qualification:
self mappings of readable regular files, `MAP_SHARED` read-only and
`MAP_PRIVATE` read or read/write, no fixed, executable, third-party or
writable shared maps. The ordinary VFS descriptor authorization and kernel
fault/leaf checks remain in force. The default build still refuses native
file mmap until the actual guest lifecycle and installation gates pass.

The first actual BIOS installer-root trial on IPC56 passed the original
shared mmap invocation, ordinary shared reads, the first normal file
fork and unmap cases, and reached private `COW_WRITE`; the process then
received SIGSEGV. MFS independently passed. The native kernel does not
implement a general physical-to-physical copy, so the trial's live file
COW path now lets the already authenticated kernel COW operation copy the
single checked source leaf into its private destination. This uses the
existing exact delivered write fault and checked virtual transfer, not a
new general physical-copy permission. If the destination transfer fails,
the previous RO leaf is restored before error return; the reader and cache
roles remain unchanged. The ordinary local kernel fixture checks successful
byte copying and rollback when the destination transfer fails. Actual guest
COW qualification is still pending.
A subsequent actual local trial with the fault-scoped COW copy reached
`map_exec_regions_reparent` and stopped on its old assertion allowing only
pinned and anonymous regions. An ordinary exec moves the VM metadata
container but does not transfer or change the file descriptor/physical
references themselves. The reparent routine now includes the validated
mapped-file type and requires its retained file reference; ordinary tests
verify that the region changes its address-space owner while the file
reference, borrowed page, private COW and hole remain attached to it.

The third actual local BIOS installer-root trial in IPC56 completed with
`ARCHIVEQA_FILE_MMAP_OK` and `ARCHIVEQA_INSTALL_MFS_OK`. The existing guest
file probe passed its shared reads, unmaps, private COW, fork and exec
lifetime checks and file readback. The independent RAM-image MFS installer
fixture also passed mkfs, byte comparison and read-only fsck as UID 1001.
This is a genuine guest mmap result for the explicitly enabled trial,
not a SATA installation or qualification of all possible mmap flags.
The independently built IPC120 guest subsequently passed the same actual BIOS
installer-root fixture with both success markers and normal exit. Both
profiles are therefore qualified for the existing installer test with the
explicit trial enabled. Cold first-write into an absent private page and
writable MAP_SHARED remain outside this qualification; default activation
and SATA installation still require separate qualification.
