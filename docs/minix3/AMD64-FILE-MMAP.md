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
