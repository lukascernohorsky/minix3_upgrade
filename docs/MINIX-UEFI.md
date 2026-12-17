# Native MINIX x64 UEFI development profile

The imported NetBSD EFI sources and MINIX BIOS libi386 are from incompatible
generations. The dedicated MINIX build profile uses the native NetBSD
`bootx64/multiboot64.S` trampoline and GNU-EFI's firmware filesystem services,
not GRUB or QEMU direct kernel loading. It loads the real ELF32 kernel at its
physical PT_LOAD addresses, loads the 12 release modules in ABI order, builds
a 32-bit Multiboot1 information structure from the EFI memory map, exits boot
services, and transfers control using the existing native NetBSD trampoline.

This first profile intentionally uses the serial console and fixed release
paths on the ESP; it does not yet implement the general NetBSD boot.cfg menu
or GOP console. The unmodified BIOS HDD/ISO tests remain mandatory. A separate
64 MiB ESP HDD is built and its OVMF boot must reach a root login and pass the
same shell checks. No direct boot fallback can satisfy this test.

Build the x64 EFI application on a host with GNU-EFI:
`sh releasetools/build_minix_efi.sh /tmp/bootx64.efi`.
For a release image supply `EFI_SIZE=67108864 EFI_BOOTX64=/tmp/bootx64.efi`
to the existing x86 HDD image script.

UEFI status is experimental until the OVMF gate passes. Physical hardware,
GOP/keyboard console, IA32 UEFI and Secure Boot are not validated by this
profile. Secure Boot must be disabled.

The QEMU gate passed in [CI #54](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/49887658387)
for both BIOS and UEFI HDD/ISO. That result does not cover physical hardware.

## M08a: native UEFI installation medium (experimental)

The `cd` build profile uses `bootcd=1 cdproberoot=1` rather than a fixed HDD
root. `build_minix_uefi_iso.sh` creates a separate UEFI-only El Torito ISO
from the existing installation ISO using the real release kernel and modules.
The original BIOS ISO and HDD profile remain unchanged. CI must boot the
new ISO with OVMF, no HDD and fresh firmware variables, authenticate root,
verify the installation set and locate `setup`. This gate does not install a system.

## M08b: installing to a fresh target disk

The UEFI ISO carries a separate 64 MiB FAT32 installer payload at
`/usr/i386/binary/uefi-esp.img`, also accessible through the original
`/i386` symlink. Mapping below that symlink during ISO mastering would
replace it with a directory and hide the release sets from `setup`. The
builder verifies that the symlink survives. The installer payload contains the **HDD** EFI profile (not the
El Torito CD profile) and the matching release kernel/modules. The ISO
builder verifies the embedded image byte-for-byte, and the OVMF CD check
requires it to be readable in the guest. The current installer does not
write this payload. It must not be used to replace an existing ESP.

The remaining acceptance criteria are to create a MINIX partition and an EFI System Partition on
an empty target disk, install the native loader and payload, and independently
boot the installed disk with fresh OVMF variables and no ISO.
