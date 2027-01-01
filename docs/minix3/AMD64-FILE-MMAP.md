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
