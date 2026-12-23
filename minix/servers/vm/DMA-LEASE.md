# Experimental VM-internal DMA retention

The USB2 controller work exposed a lifetime problem common to bus-master
drivers: ordinary `alloc_contig()` allocations belong to the driver
address space and VM frees mappings during exit. In PCI, `_pci_release`
currently clears a reservation without proving that the device has stopped
DMA. RS cannot rely on its later cleanup call to fence those freed pages.

This change provides a **VM-private building block**, not a new driver
API. No VM IPC request, RS grant, user mapping, device enable, driver
change or reclaim API is added. Existing drivers keep their current
behavior. In particular no EHCI, UHCI, VirtIO, or Ethernet controller
uses this allocator yet.

## Invariants

* Only an internal VM caller may invoke `vm_dma_lease_acquire()`.
  The function validates a live full endpoint including generation, rejects
  an exiting endpoint and VM itself, and rejects multiple VM instances.
  The supplied PCI segment-zero BDF is metadata, not an authenticated
  reservation. The future caller must obtain the device identity and
  owner from trusted PCI state rather than a driver-provided assertion.
* The VM event loop serializes lease transactions. The allocator takes
  contiguous zeroed physical pages directly from VM's free bitmap, not
  a process mapping. There is no mapping or unmap path in this stage,
  and no `free_mem()` call in either lease implementation.
* Only page-aligned lengths from 4 KiB to 64 KiB are accepted. There
  are 16 slots and at most **1 MiB** of held pages in valid allocations
  per VM boot (including quarantined slots). Duplicate BDF, exhausting
  the table, bad endpoint/generation, bad token or physical-address
  overflow are refused. Tokens are unique for this table lifetime;
  quarantined slots are not reused.
* If an ostensibly successful allocator returns a misaligned, zero,
  overflowing or overlapping span, the record is quarantined and the
  entire table is poisoned: no further leases can be allocated.
  The VM allocator contract requires that a failed allocation retain
  no pages. The error-path quarantine is conservative, not a way to
  silently discard or free dubious memory.
* A lease can only move from active to quarantined, through exact
  endpoint/BDF/token matching or the owner teardown hook. Duplicate
  quarantine is distinguishable from success. `free_proc()` marks
  leases before tearing down mappings (on exit or exec clear), and
  a future endpoint with the same slot number cannot claim that BDF.
* VM cannot create a second VM instance while any record remains.
  RS update/prepare refuses a participating lease owner or VM itself
  while leases exist. These safeguards are not proof that VM stateful
  restart or arbitrary live-update rollback is safe. The table and
  allocator bitmap must be kept consistent across VM recovery before
  enabling any DMA consumer.

Quarantine deliberately does not reclaim anything. Even a claimed
controller stop cannot release pages because no trusted device fence
is implemented. A later function must not simply call `free_mem()`
because the owner reports that a transfer ended. Never use a warm
reboot as a substitute for a proven device reset or DMA fence.

## Before public use

1. Have PCI/RS authenticate the exclusive reserved device and full
   endpoint at creation and forbid competing ownership during teardown.
   Define a private, versioned protocol and strict call ACLs. A PCI
   device ID alone is not proof of ownership.
2. Expose a revocable mapping of just the exact VM-pinned span to the
   authorized driver, with no arbitrary physical mapping or lease
   reassignment. Mapping removal must not release physical pages.
3. On normal stop, crash or explicit revoke, stop new submissions,
   quiesce the controller using device-specific bounded stop/reset,
   clear MASTER and read back PCI command, then prove no in-flight
   DMA transaction remains. If available, invalidate/fence IOMMU
   translations. If any step fails or is ambiguous, keep the lease
   quarantined and do not authorize a new owner. Pending DMA must
   not access a newly assigned physical page.
4. Only after a trusted quiescence proof and revocation of any CPU
   mappings/aliases may VM reclaim a lease. Add exact generation
   and token fencing (with no token reuse during stale requests),
   recovery of the lease registry after VM/PCI/RS failure, and ensure
   no cyclic synchronous IPC between VM, PCI, PM and RS.
5. Qualification must cover owner killed at every stage (including
   during async DMA), PID/endpoint reuse, duplicate/stale revoke,
   failed PCI readback/reset, quarantined capacity exhaustion,
   VM restart and RS recovery, forced power-cycle, and a real QEMU
   device transaction. Test IOMMU and non-IOMMU cases. Do not enable
   in physical hardware by default.

## Local verification

```sh
sh releasetools/test_vm_dma_lease.sh
# Linux x86 with GCC, GNU ld and i386 execution (or qemu-i386):
sh releasetools/test_vm_dma_lease_i386.sh
# Or compile/link production i386 wrapper + VM exit/RS syntax only:
sh releasetools/test_vm_dma_lease_i386.sh --compile-only
```

The host C test exercises the same production registry, including
capacity, generation isolation, duplicate BDF, allocator error,
duplicate quarantine, retained pages, invalid ranges, overlap and
poisoned-table refusal. The freestanding i386 fixture links real
MINIX-header VM wrapper code against a simulated physical allocator
and generation-aware VM process table. It has no real DMA or VM
processes; it is not a QEMU guest test. On a host lacking native i386
execution and qemu-i386, use compile-only mode and report that the
wrapper fixture was not executed.
