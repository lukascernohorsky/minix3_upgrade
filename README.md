# MINIX 3 Upgrade

**English** | [Čeština](README.cs.md)

This development project is moving MINIX 3 to the NetBSD 11 userland while retaining the MINIX microkernel, IPC and ABI. The documented system targets **i386**. On UEFI systems it boots through a native **x86-64 EFI loader derived from NetBSD**, without GRUB. The EFI loader does not make the kernel 64-bit.

## Start here

- [Build MINIX and create boot images](docs/minix3/BUILD.md)
- [Install from USB or CD, or reinstall an existing system](docs/minix3/INSTALL.md)
- [Run tests in QEMU and read GitHub Actions results](docs/minix3/TESTING.md)
- [Troubleshoot builds, boot and installation](docs/minix3/TROUBLESHOOTING.md)

## Choose an image

| Extracted file | What it is for | What it is not |
| --- | --- | --- |
| `minix_x86_usb_display.img` | x64 UEFI USB installer with screen and keyboard support. Start here for a first PC test. | A Legacy BIOS image |
| `minix_x86_usb.img` | x64 UEFI USB installer with a serial console. Use it for automated QEMU tests and logs. | A reliable way to see output on a machine without an accessible serial console |
| `minix_x86_uefi.iso` | x64 UEFI installation CD/DVD or virtual optical media | A USB image |
| `minix_x86.iso` | Legacy BIOS installation CD/DVD or virtual optical media | A UEFI or USB image |
| `minix_x86.img`, `minix_x86_uefi.img` | Prebuilt system disks, mainly for VMs and development. The first is for BIOS; the second supports BIOS and UEFI. | USB installers |

Build the images yourself or download the relevant artifact from a completed [GitHub Actions run](https://github.com/lukascernohorsky/minix3_upgrade/actions). Artifacts belong to a specific commit, expire and may require sign-in.

## What has been tested

- [CI #66](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/50146551998) tested login on the display and keyboard input in QEMU after USB and SATA boot. [CI #70](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/50340264769) also tested USB-to-SATA/AHCI installation, boot without USB, and checks on the installed system.
- [CI #73](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/50514602395) tested BIOS and UEFI/CD on the integration branch, but skipped clean USB-to-SATA installation and the GPT reinstall modes. For the combined suite, check individual results in [CI #74](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/50528701384). Earlier passing runs do not establish that the combined suite passes.
- QEMU results do not establish compatibility with a specific PC. The built-in keyboard, USB keyboard and display must be tested separately on hardware. The UEFI installer runs from RAM after boot; that does not imply general USB storage support in a running MINIX system or production-ready NVMe boot.

**Do not run the installer on your first hardware boot.** Verify that you can log in from USB, then test installation on a dedicated, empty SATA SSD. See [the installation guide](docs/minix3/INSTALL.md).

These commands match [source snapshot `401ace0f`](https://github.com/lukascernohorsky/minix3_upgrade/tree/401ace0f86cfabc7d709392b933dbd2db7086222), a development revision rather than a stable release.
