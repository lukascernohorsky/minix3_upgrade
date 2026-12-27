# MINIX 3 Upgrade

**English** | [Čeština](README.cs.md)

This development project is moving MINIX 3 to the NetBSD 11 userland while retaining the MINIX microkernel, IPC and ABI. The documented system targets **i386**. On UEFI systems it boots through a native **x86-64 EFI loader derived from NetBSD**, without GRUB. The EFI loader does not make the kernel 64-bit.

## Start here

- [Build MINIX and create boot images](docs/minix3/BUILD.md)
- [32-bit and planned native 64-bit build targets](docs/minix3/ARCHITECTURE.md)
- [Install from USB or CD, or reinstall an existing system](docs/minix3/INSTALL.md)
- [Run tests in QEMU and read GitHub Actions results](docs/minix3/TESTING.md)
- [Troubleshoot builds, boot and installation](docs/minix3/TROUBLESHOOTING.md)
- [Portable driver architecture and contribution guidelines](docs/minix3/DRIVER-ARCHITECTURE.md)

## Choose an image

| Extracted file | What it is for | What it is not |
| --- | --- | --- |
| `minix_x86_usb.img` | Unified x64 UEFI USB installer, display and keyboard by default; switch to serial in the boot menu. | A Legacy BIOS image |
| `minix_x86_usb_bios.img` | Experimental Legacy BIOS installer USB (Eee PC, Atom N270/2 GiB). | Not a UEFI image or proof of native USB driver support. |
| `minix_x86_uefi.iso` | x64 UEFI installation CD/DVD or virtual optical media | A USB image |
| `minix_x86.iso` | Legacy BIOS installation CD/DVD or virtual optical media | A UEFI or USB image |
| `minix_x86.img`, `minix_x86_uefi.img` | Prebuilt system disks, mainly for VMs and development. The first is for BIOS; the second supports BIOS and UEFI. | USB installers |

Build the images yourself or download the relevant artifact from a completed [GitHub Actions run](https://github.com/lukascernohorsky/minix3_upgrade/actions). Artifacts belong to a specific commit, expire and may require sign-in.

## What has been tested

The fully qualified i386 checkpoint [`stable/ci-2026-12-26-117`](https://github.com/lukascernohorsky/minix3_upgrade/tree/stable/ci-2026-12-26-117) (`d09b027`) passed [CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036): all 19 jobs succeeded, with no required test lane skipped. It is the stable/master reference as of 26 December 2026.

- Separate parallel BIOS and UEFI jobs, optical installation and installed IDE/SATA boot.
- Clean USB-to-SATA/AHCI installation, MBR and GPT reinstall (R preserves /home, F formats it), relocated disk boot and installer safeguards.
- Both console modes from the same USB image; display and emulated keyboard after installation.
- POSIX, VM checks, C/C++, parallel processes, random service restart, ACPI poweroff, and SMP with 2/4/8 CPUs.
- [Verified USB artifact](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036/artifacts/17917066129) and [HDD/ISO images](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036/artifacts/17917296643). Artifacts may expire.
- [Experimental BIOS USB for Eee PC 1000H](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036/artifacts/17916701133); Atom N270/2 GiB QEMU profile passed; physical hardware is not yet verified.

QEMU does not establish compatibility with a specific PC. The built-in keyboard, USB keyboard and display must be tested separately on hardware. The UEFI installer runs from RAM after boot; that does not establish general USB storage support in a running MINIX system or production-ready NVMe boot.

**Do not run the installer on your first hardware boot.** Verify that you can log in from USB, then test installation on a dedicated, empty SATA SSD. See [the installation guide](docs/minix3/INSTALL.md).

The detailed build recipe identifies its historical source snapshot. Newer development PRs are not part of this stable qualification until their exact integrated revision passes full CI and is promoted. The native amd64 port remains independently experimental.


### Qualification in progress
[CI #106](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51347132384) passed 18/19 jobs including acceptance, but final ISO/HDD packaging was cancelled; it is not a new stable checkpoint. [CI #107](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51464060550) failed in the pre-build test-harness check because its expected OVMF filenames still referred to the old firmware pair; no OS runtime lanes executed. After correcting the fixture, CI #108 qualified Ubuntu 24.04 for i386 (19/19 jobs, including acceptance and image packaging). [CI #109](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51661558606) subsequently passed the full 19-job i386 suite and became the prior stable/master reference. CI #110 subsequently superseded it with all 19 jobs passing. CI #111 failed a stale pre-build reinstall-matrix fixture and #112 failed compilation (missing explicit structure member initialization under the target Clang warning policy). Both were corrected before #113, which passed all 19 jobs including the mandatory 27-group offline preflight and final packaging. CI #114 failed at the DDEKit callback type after the production libc build; the explicit callback cast preserves the existing call ABI. [CI #115](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51925713161) then passed all 19 jobs and superseded #113. CI #116 rejected the release at checkflist because the new installed utility_helpers.h was missing from minix-comp. After fixing the release list and adding the early exact header inventory check, [CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036) passed all 19 jobs and superseded #115. Native amd64 is a separate development port; its experimental boot smoke is not a running complete MINIX system.

Physical Eee PC acceptance: [QA checklist](docs/minix3/EEE1000H-QA.md).
