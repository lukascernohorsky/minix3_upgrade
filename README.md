# MINIX 3 Upgrade

**English** | [Čeština](README.cs.md)

This development project is moving MINIX 3 to the NetBSD 11 userland while retaining the MINIX microkernel, IPC and ABI. The documented system targets **i386**. On UEFI systems it boots through a native **x86-64 EFI loader derived from NetBSD**, without GRUB. The EFI loader does not make the kernel 64-bit.

## Start here

- [Build MINIX and create boot images](docs/minix3/BUILD.md)
- [Install from USB or CD, or reinstall an existing system](docs/minix3/INSTALL.md)
- [Run tests in QEMU and read GitHub Actions results](docs/minix3/TESTING.md)
- [Troubleshoot builds, boot and installation](docs/minix3/TROUBLESHOOTING.md)
- [Portable driver architecture and contribution guidelines](docs/minix3/DRIVER-ARCHITECTURE.md)

## Choose an image

| Extracted file | What it is for | What it is not |
| --- | --- | --- |
| `minix_x86_usb.img` | Unified x64 UEFI USB installer, display and keyboard by default; switch to serial in the boot menu. | A Legacy BIOS image |
| `minix_x86_uefi.iso` | x64 UEFI installation CD/DVD or virtual optical media | A USB image |
| `minix_x86.iso` | Legacy BIOS installation CD/DVD or virtual optical media | A UEFI or USB image |
| `minix_x86.img`, `minix_x86_uefi.img` | Prebuilt system disks, mainly for VMs and development. The first is for BIOS; the second supports BIOS and UEFI. | USB installers |

Build the images yourself or download the relevant artifact from a completed [GitHub Actions run](https://github.com/lukascernohorsky/minix3_upgrade/actions). Artifacts belong to a specific commit, expire and may require sign-in.

## What has been tested

The development checkpoint [`stable/ci-2026-12-22`](https://github.com/lukascernohorsky/minix3_upgrade/tree/stable/ci-2026-12-22) (`6af8c58`) passed [CI #96](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51037375441): all 14 jobs succeeded, with no required test lane skipped.

- Separate parallel BIOS and UEFI jobs, optical installation and installed IDE/SATA boot.
- Clean USB-to-SATA/AHCI installation, MBR and GPT reinstall (R preserves /home, F formats it), relocated disk boot and installer safeguards.
- Both console modes from the same USB image; display and emulated keyboard after installation.
- POSIX, VM checks, C/C++, parallel processes, random service restart, ACPI poweroff, and SMP with 2/4/8 CPUs.
- [Verified USB artifact](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51037375441/artifacts/17543557905) and [HDD/ISO images](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51037375441/artifacts/17545491424). Artifacts may expire.

QEMU does not establish compatibility with a specific PC. The built-in keyboard, USB keyboard and display must be tested separately on hardware. The UEFI installer runs from RAM after boot; that does not establish general USB storage support in a running MINIX system or production-ready NVMe boot.

**Do not run the installer on your first hardware boot.** Verify that you can log in from USB, then test installation on a dedicated, empty SATA SSD. See [the installation guide](docs/minix3/INSTALL.md).

These commands match [source snapshot `6af8c58`](https://github.com/lukascernohorsky/minix3_upgrade/tree/6af8c58f98307fc1b381f20e5032209c0ca05d55), a development revision rather than a stable release.
