# Experimental NVMe controller identity metadata

This is a machine-independent CPU-only diagnostic core, not a native
NVMe service. It interprets a caller-supplied, complete 4096-byte
controller identity snapshot that has already been safely collected.
It reports vendor and subsystem vendor IDs, controller ID, raw version,
serial/model/firmware strings. Printable space-padded text is converted
to local terminated strings; trailing zero padding is also tolerated.
Interior spaces are preserved. No observed string establishes authenticity,
capacity or storage access, and no actual device serial is printed by
this module.

Source field layout: pinned [NetBSD 11 nvmereg.h](https://github.com/NetBSD/src/blob/654655e59c0a07a220db08a3e12954e2dd33b064/sys/dev/ic/nvmereg.h)
(revision 1.19). The ISC-style notice is retained in nvme_identity.c.
The module reuses only the existing little-endian read helper from
nvme_wire.h with fixed field widths. It does not add or invoke any
command-construction helper. Existing restricted namespace geometry
logic is unchanged; controller identity does not establish a supported
namespace format or block device.

No actual commands, queue activity, mapping, PCI/MMIO/PIO operations,
IRQ, DMA, disk I/O, service registration or automatic boot behavior are
introduced.

Run normal CPU-only host fixture and real MINIX-header i386 objects:

```sh
sh releasetools/test_nvme_identity.sh
```

With a separate native amd64 header checkout, qualify the same common
source for ELF64 target objects alongside ELF32:

```sh
NVME_IDENTITY_UBSAN=1 sh releasetools/test_nvme_identity.sh --amd64-tree ../minix-amd64-port
```

Actual native amd64 header revision is printed; missing headers on i386
are explicitly reported. These tests are not native service linking,
guest NVMe runtime, installation, or boot from NVMe. Independent frontend,
service, storage and physical qualification stages remain outstanding.
