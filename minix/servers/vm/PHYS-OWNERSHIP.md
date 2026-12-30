# VM-private physical ownership for VirtIO memory devices

This infrastructure is built into VM on both data models. It is an
allocator-integrated, **disabled-by-default prerequisite**, not a
driver-facing service or a completed VirtIO driver. It adds no VM IPC
call, no grant, no kernel privilege and no public ABI. Its private entry
points are in `phys_owner.h`. Currently no trusted platform aperture
producer, PCI/RS ownership broker, or architecture fence producer calls
them on a booted system. Do not expose a wrapper which trusts assertions
from the driver as evidence of any of these prerequisites.

## Shared policies

* The normal free bitmap and its existing fast page cache remain the
  allocator. Five extra bitmaps track known RAM, device ranges, hotplug
  ranges, held pages and frozen pages (640 KiB total in the current
  4-GiB, 4-KiB-page allocator). No physical page is removed from a
  process's normal region accounting by lending it.
* A binding identifies a complete live MINIX endpoint (with generation),
  RS-assigned system ACL, PCI segment-zero BDF, device kind, and strictly
  increasing reservation incarnation. An internal, trusted PCI/RS
  broker must have established exclusive ownership first. Replayed
  incarnations, competing BDFs and stale handles fail. Binding is not
  inferred from an arbitrary endpoint or PCI configuration value.
* A separate, positive platform authorization is required for Memory and
  PMEM: exact base/length, block granularity, BDF and intended resource
  type. It protects the whole aperture before any subrange is registered.
  Missing RAM in the boot map is **not** authorization. Firmware, MMIO,
  kernel memory, boot artifacts and other devices must have been excluded
  by the platform provider. The allocator also rejects known RAM,
  overlapping apertures, and existing direct physical mappings, including
  lazy mappings found by the real region AVL traversal.
* Normal `VM_MAP_PHYS` rejects overlapping device pages after rounding
  to page boundaries, even if the caller already has an ordinary mapping
  privilege. Normal `free_mem` refuses held device pages; it cannot be
  used as a lease release. Frozen hotplug pages returned by their
  existing consumers are retained, never added to the free bitmap.
* VM serializes the whole transaction against normal allocation and
  mapping. Each range has a monotonic 64-bit handle, and each operation
  a distinct monotonic transaction ID; wrap refuses further operations.
  The broker must claim a one-shot permit immediately before queuing the
  exact operation. It must not resend a claimed operation on timeout.
  ACK requires both the permit and the independent proof, if applicable.
  NACK means a positively established rejection or non-submission.
  Ambiguous completion, timeout, lost owner, or failed required scrub
  quarantines the entire device incarnation. A reset notification is not
  by itself a fence. No recovery/reclaim of quarantined ranges is supplied.
* Revocation of the RS service ACL, PM pre-exit, actual exit and exec
  clear invalidate bindings. Online memory is removed from allocation
  immediately on loss of owner, even if consumers still hold pages.
  It is never assumed to be safe to unplug those consumers. A broken
  allocator invariant fails closed. Participating service and VM
  live updates/multiple VM instances are refused; even generation
  tombstones and protected apertures block unqualified VM update.
  VM crash recovery with active ownership is not yet qualified. Do not
  enable a consumer until RS can prevent an unsafe restart or restore
  the exact ownership state and allocator consistently.

## Device-specific transactions

| Device | VM transition | Independent evidence |
| --- | --- | --- |
| Balloon | VM reserves directly from free RAM → HELD → INFLATING → BALLOONED → DEFLATING → free | Range DMA/alias fence before inflation; clear after fence, before exposing PFNs; matched successful deflation confirming the host released the range before scrub/reuse. A failed or ambiguous clear/transfer keeps the pages held. |
| Memory | trusted OFFLINE aperture → PLUGGING → ONLINE → UNPLUGGING → OFFLINE | Matched successful PLUG before scrub/allocator admission. Before UNPLUG, withdraw the entire free range; reject if even one page is allocated/pinned. Then require an independent range DMA/alias fence before sending. ACK remains offline; definite NACK re-admits still-plugged memory after scrub. |
| PMEM | authorized PMEM_CLEAN → PMEM_DIRTY → PMEM_FLUSHING → PMEM_CLEAN | Bounded VM-internal physical copies, never normal RAM admission or scrub. Every attempted write can be dirty, including partially failed copy. Freeze writes for FLUSH, require CPU cache writeback/order for the exact transaction before sending; only then a matched device FLUSH ACK can mark guest writes clean. Initial CLEAN means no writes by this VM, not a proof of preexisting durability. |

Only the trusted broker can attest operation completion. The future range
fence must establish that previous DMA cannot reach the withdrawn span,
including DMA started before a driver frees a page; a clear free bitmap
is not sufficient. There is deliberately no assertion-only driver IPC for
the fence. Similarly the PMEM writeback callback is only for a trusted
architecture implementation which actually performs writeback and ensures
ordering, not for the PMEM driver. The current bounded PMEM copy primitive
accepts only a **resident internal VM buffer** (not a user pointer/grant);
future asynchronous grant transport must be designed separately.

VirtIO Memory additionally requires the host/transport contract to keep
already plugged RAM valid across service failure/reset; freezing guest
allocations does not magically preserve hostile or removed backing.
The present removal policy is conservative: no migration, no forcibly
unmapping consumers, no removal of partly occupied blocks. A frozen range
is deducted from usable total pages even while preexisting consumers
may continue holding it; they must never acquire more pages there.

## Limits

Current native VM allocator still covers physical addresses below 4 GiB,
on **both** i386 and AMD64. Wire-facing addresses/tokens are 64-bit; no
unchecked narrowing. Current caps: 256 live/retained ranges, 32 distinct
device BDF slots (last incarnation tombstones retained), 32 platform apertures,
64 MiB total balloon capacity including quarantine (2 MiB per allocation),
1 GiB per external aperture, 64 MiB per Memory transaction, 4 KiB per
PMEM copy. Apertures and quarantined records are retained for VM
lifetime. No arbitrary physical mapping, DAX, high-memory allocator,
migration, or automatic quarantine reclamation is introduced.

## Qualification

```sh
sh releasetools/test_vm_phys_owner.sh
sh releasetools/test_vm_dma_lease.sh
sh releasetools/test_vm_dma_lease_i386.sh --compile-only
sh releasetools/test_vm_checked_range.sh
```

The new test links production `alloc.c`, `phys_owner.c`, `mmap.c`,
`regionavl.c` and `acl.c` for i386 UP/SMP and AMD64 IPC 56/120.
It compiles actual exit and RS integration objects. It executes on
available Linux x86 hosts (including ELF32 if supported), and runs
UBSan on the ELF64 56-byte fixture. Kernel copy/fence/device results
and region creation are fixture-controlled; this exercises the actual
allocator and ownership policy, not hardware. It covers authorization,
stale generations, overlap/lazy direct mapping, range alignment,
single-use transaction permits, all-or-nothing withdrawal, ACK/NACK,
uncertainty, owner loss with outstanding page allocation, later frees,
scrub failure, PMEM persistent-data non-scrubbing and writeback proof,
record exhaustion/reuse, and generic-free guard.

Next before enabling hardware: actual PCI/RS broker and trusted range
source, real DMA/CPU fences, crash policy, driver request completion,
guest and backend tests for all three devices including kill/reset
during each transition, stale completion and physical persistence
after host restart. VM recovery, guest operation and persistence have
not been tested by this change.

### PCI/RS admission prerequisites (2026-12-30)

The existing RS PCI ACL exchange now stages and validates the whole record
before publication. Both rule counts are bounded before RS copies rules;
PCI rejects invalid counts, incomplete identity labels and competing records
for one endpoint, and the existing device-visibility checks refuse invalid
records. The ordinary boot-service ACL import checks counts as well. This
is validation of the existing RS-only ACL path, **not** a new VM binding,
physical mapping or Balloon permission. No driver-facing interface changes.

The existing PCI containment experiment is deliberately restricted to its
USB2 scope, and its master-disabled result is explicitly *not* a range
fence. The new VM ownership registry must stay inactive until a trusted
producer can retain the exact RS service generation and exclusive PCI
reservation throughout the operation, establish independent range-specific
DMA/alias quiescence, handle service/VM failure without unsafe reuse, and
observe matched device completion. An interruption must retain uncertain
pages. The first operational consumer should be Balloon only, using normal
free RAM reserved by VM, not caller-provided addresses. A readback of a
PCI command register, successful host fixture, or asserted driver flag is
not enough to activate it.

### Shared revocation lifecycle (2026-12-30)

VM now uses one internal revocation path for both legacy DMA leases and
physical page ownership. It runs on actual PM pre-exit, final teardown,
RS privilege change and direct ACL removal. An ACL replacement does not
revive the device's previous incarnation. Repeated notifications remain
idempotent; all uncertain reservations stay retained, and page/accounting
state is not released merely because an endpoint is stopped or revoked.
The host fixture links both real registries and the actual PM pre-exit
handler, including the ACL removal/reassignment and repeated-exit cases.
The physical array and device actions are fixtures, not a hardware fence.

This completes a shared revocation prerequisite, not actual DMA drain or
VM crash recovery. The existing containment result is still not a reclaim
certificate. Balloon stays inactive until the independent range-specific
fence and restart policy are qualified on the real transport; no workaround
may assert successful quiescence from a message or process stop alone.
