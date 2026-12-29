# i386 AHCI forced writes and cache completion

[Czech](AHCI-FORCEWRITE.cs.md)

The SATA driver retains ordinary DMA and NCQ transfers and the existing
explicit `DIOCFLUSH` command. The block-device `BDEV_FORCEWRITE` flag means
that a write must not be reported complete while it is still volatile.
For ATA devices advertising native Force Unit Access (FUA), the existing
FUA command is used and no redundant follow-up flush is added. Otherwise,
the successful ATA write is followed by the existing cache-flush command;
a transfer failure, medium change, or flush failure cannot be reported as a
successful forced write. ATAPI command selection is unchanged.

The multithreaded block-driver dispatcher now takes its existing exclusive
barrier for forced WRITE/SCATTER requests (including their flush), just as
for explicit non-transfer requests. Normal read/gather and non-forced
write/scatter requests still use the ordinary concurrent barrier. This is
necessary because AHCI cannot issue a non-NCQ flush while other NCQ commands
are pending. No new locking interface or kernel mechanism is introduced.

The existing ATA identification rule requires FLUSH CACHE even when there
is no write-cache capability. A capability flag is not an observation of
the currently enabled cache setting. If a necessary flush is unexpectedly
absent from an ATA device's advertised capabilities, the driver refuses a
non-FUA forced write before mapping buffers or issuing the data command.
Existing identification, partition, alignment, and DMA constraints remain
unchanged. No change is made to device discovery or activation.

From the source root, execute:

```sh
sh releasetools/test_ahci_bounds.sh
```

This retains existing arithmetic and mapping checks, then tests the actual
AHCI transfer callback, ATA command construction and cache-flush functions
with a local in-memory disk/cache and ordinary device-completion stand-ins.
The model exercises 512-byte and 4096-byte logical sectors, DMA and NCQ,
ordinary and forced transfers, explicit flush, native FUA, final sector,
readback, EOF, cache-flush capability refusal, transfer/flush failures, and
medium-change handling. The real dispatcher predicate is checked separately.
Normal and UBSan builds run; the full driver and dispatcher are compiled
as actual ELF32 objects for UP and SMP. No native ELF32 program or physical
hardware is executed by these tests. The optional `AHCI_TARGET_HEADERS`
argument via environment selects a matching staged i386 header tree.

Local validation on the candidate used 129 unchanged dependencies verified
against the exact i386 revision. The prior source failed the normal
forced-write completion fixture, while the corrected source passed under
both sh and Bash. Physical Eee PC SATA SSD, actual 4Kn media, QEMU/bhyve
persistence and performance remain separate native qualification tasks.
