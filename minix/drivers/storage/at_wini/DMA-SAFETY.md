# ATA/ATAPI DMA range and stop hardening

The former scatter/gather code used `sys_umap(VM_GRANT)` on offset
zero for a limited contiguous range, then unconditionally added
the already-consumed bytes to the physical address. This assumed
a different virtual/grant range was both authorized and physically
contiguous. It also ignored DMA direction. In a split request,
the resulting PRD could refer to a page outside the validated
grant or beyond the contiguous physical span.

The driver now uses `sys_vumap()` with the actual grant or SELF
address, the exact consumed offset, requested length (including
the offset for the API), and VUA_READ for disk writes / VUA_WRITE
for disk reads. The kernel may return only a prefix when the
physical vector is full; reject any result whose physical lengths
do not sum to the requested bytes. Split only verified physical
spans at IDE 64-KiB boundaries, reject non-word-aligned ranges,
32-bit address overflow, PRDT capacity and table boundary errors.
A zero PRD count encodes exactly 64 KiB. No partial table is
published. The service receives VUMAP permission. The PRDT
allocation is aligned to 64 KiB. Ordinary successful direct
DMA paths still use the same IDE commands and data direction;
when a range cannot be mapped, PIO fallback is allowed only if
its per-sector path can handle those vectors. Request arithmetic
now checks byte totals and ATAPI READ10 block-count bounds.

Both ATA and ATAPI attempt a bounded bus-master stop and read
back the START and BM_ACTIVE bits before booking completion,
retrying a failed interrupt/transfer, or switching to PIO.
If stopping fails, poison further I/O on the entire controller
instance (the PRDT is shared), and report EIO; do not retry or
silently count successful bytes. A failed command-start syscall
can have reached hardware, so attempt stop even on that error.
ATAPI now also updates the consumed offset following successful
DMA, and resets device state before error fallback.

**Limit:** START/BM_ACTIVE readback is not a universal hardware
posted-DMA drain proof. On a stop failure, the direct DMA may still
be in flight; returning EIO is not proof that caller pages are safe.
The existing driver and RS cannot yet retain user grants or PRDT
physical pages across an unverified stop, driver death or restart.
A persistent DMA lease, trusted PCI/RS device halt/drain and
quarantine policy are required before claiming crash-safe DMA.
Physical hardware and QEMU guest runtime still require independent
qualification; on unreliable controllers disable DMA via
`ata_no_dma=1` rather than qualifying unverified hardware.

Local `sh releasetools/test_at_dma_prdt.sh` exercises actual PRDT
builder and extracted production setup/stop functions against mock
MINIX syscalls, not hardware. It tests grant offset/direction,
partial vectors, 64-KiB boundary, table capacity, invalid physical
addresses, no publication on mapping failure and stop failure.

Second-stage review extends poisoned state to new open, flush, reset
and all central ATA/ATAPI command helpers. Metadata queries and close
accounting need not perform a hardware transfer. An interrupt status
read, acknowledge, native IRQ rearm, error-register read or driver
receive failure must not panic before the DMA request can stop its
engine. The waiter now receives an error and invalidates device
initialization for recovery; native shared IRQs with a failed
acknowledgement are not rearmed by that callback. The existing
compatibility-hook IRQ_REENABLE policy remains unchanged. Floating
all-ones status is rejected, and out-of-range notification IDs
cannot be used in a bit shift. Existing ATA IDENTIFY and shared IRQ
regressions remain required along with new fault-injection fixtures.
