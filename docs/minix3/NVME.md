# M11: native NVMe storage and NetBSD driver port

**English** | [Čeština](NVME.cs.md)

## Status and opt-in acceptance

The MINIX snapshot `6af8c58` contains `minix/drivers/storage/nvme/nvme_wire.h` and the `test_nvme_wire.sh` host fixture for protocol helpers, initially limited to 512-byte logical blocks without metadata/protection. It does not have a complete NVMe driver or integration in the storage Makefile, service configuration, MAKEDEV or early boot. The EFI disk-path logic recognizes SATA/ATAPI, not native NVMe identity. Successful SATA/USB CI #96 does not verify NVMe.

The manual **MINIX experimental native NVMe root probe** workflow accepts a successful same-commit MINIX end-to-end source run and published `minix-images`. It verifies the raw SHA256 and launches OVMF with a single snapshot-backed NVMe namespace, no IDE/SATA/USB/CD/installer RAM-root or alternate boot payload. The guest must show MFS `/`, `/usr`, `/home` on the same disk (p0/p1/p2), no `bootramdisk` parameter, and perform synced regular-file write/read/delete operations plus a read-only raw block read. QMP measures actual read and write traffic on the named NVMe backend after login; firmware-only I/O does not count. The base image must remain unchanged, and the final diagnostic report must prove guest success. A missing driver or failed guest probe is a failure, never a successful skip. This is an opt-in gate, not evidence of physical support or installation onto NVMe.

## NetBSD reference import

The following upstream files have been verified at [NetBSD 11 commit 654655e59c0a07a220db08a3e12954e2dd33b064](https://github.com/NetBSD/src/tree/654655e59c0a07a220db08a3e12954e2dd33b064), and are not present in the pinned MINIX tree:

- [nvmereg.h](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/ic/nvmereg.h): registers and commands.
- [nvme.c](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/ic/nvme.c) and [nvmevar.h](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/ic/nvmevar.h): controller lifecycle, queues, completions and namespaces.
- [nvme_pci.c](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/pci/nvme_pci.c): PCI attachment and interrupt design.
- [ld_nvme.c](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/ic/ld_nvme.c): block I/O strategy and flush reference.

Record the immutable source revision and local modifications; retain all file-specific copyright, license and disclaimer notices. Adapt the reviewed hardware/protocol state-machine logic, not the NetBSD kernel framework or ld subsystem. NVMe must be a separate MINIX userspace driver with restricted privileges, blockdriver IPC/grants and SEF/RS lifecycle.

## Porting and test stages

1. Extend host wire fixtures for register bounds, queue wraps, PRP, namespace/command geometry, stale/error completion and timeouts. Do not silently accept unsupported LBA/metadata formats.
2. Implement PCI BAR reservation and mapping, aligned service-owned DMA/PRP, bounded reset/ready sequencing, synchronized admin and I/O queues and MINIX IRQ subscriptions. Verify quiescing DMA before reuse or RS restart.
3. Enumerate namespaces, add restricted system.conf entry, device nodes and partitions, stable block identity and early boot service startup. Extend native EFI device-path and identity handoff so root / fstab cannot fall back to another disk.
4. Exercise a disposable secondary NVMe image first: read/write/flush, bounds, stale completion, timeout/reset and recovery while the guest root is on an independent driver. Never restart a controller exposed as a live root before its recovery is qualified.
5. Run the native NVMe acceptance workflow against the resulting exact commit. Larger logical blocks, multiple namespaces, installation/reinstall and physical hardware need separate follow-on tests.
