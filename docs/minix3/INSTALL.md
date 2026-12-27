# Install MINIX 3

**English** | [Čeština](INSTALL.cs.md)

[README](../../README.md) · [Build](BUILD.md) · [Troubleshooting](TROUBLESHOOTING.md)

> **Two different write targets.** Creating the installer overwrites the USB drive. Installing MINIX overwrites the selected SSD. Verify both devices separately, back up your data and disconnect unrelated internal and external drives if possible. Use neither a production SSD nor a drive containing another operating system.

## 1. Download and verify the image

For both physical x64 UEFI PCs and serial-console VMs, download [`minix-usb-install-image` from CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036/artifacts/17917066129), containing the unified `minix_x86_usb.img.gz`. For optical media download [`minix-images`](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036/artifacts/17917296643) and choose `minix_x86_uefi.iso.gz` (UEFI) or `minix_x86.iso.gz` (Legacy BIOS). This reference run corresponds to stable commit `d09b02788905222dfb03b734664ea35222aa2b03`. The three image artifacts were available on 26 December 2026. If an artifact has expired, select another verified run or build the image from source.

For ASUS Eee PC 1000H (Atom N270, 2 GiB, Legacy BIOS), use the [experimental BIOS USB image](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036/artifacts/17916701133) `minix_x86_usb_bios.img.gz`. The emulated profile passed; physical boot and installation remain unverified. First boot without installing; use a dedicated empty SATA SSD.

Extract the downloaded ZIP and decompress the image if it ends in `.gz`. If you already have the raw `.img` or `.iso`, skip decompression. Renaming `.iso` to `.img` does not convert it.

```sh
gzip -dc minix_x86_usb.img.gz > minix_x86_usb.img
```

For the BIOS USB image, substitute `minix_x86_usb_bios.img.gz` and `minix_x86_usb_bios.img` in these examples. Compare the SHA-256 of the extracted file with the matching line in `SHA256SUMS.raw`. GitHub may show a different checksum for the enclosing ZIP.

```sh
# Linux:
sha256sum minix_x86_usb.img
# FreeBSD:
sha256 minix_x86_usb.img
# macOS:
shasum -a 256 minix_x86_usb.img
```

Do not use the image if the checksums differ or its originating run is unknown.

From the source checkout, use the read-only USB artifact verifier before
writing either raw USB profile. Pass the extracted image and its matching
run's manifest (substitute `minix_x86_usb_bios.img` for the BIOS profile):

```sh
sh releasetools/verify_minix_usb_artifact.sh minix_x86_usb.img SHA256SUMS.raw
```

The command checks SHA-256 and the expected raw USB layout. UEFI uses an
MBR without legacy boot code, one ESP starting at 1 MiB with the MBR active flag unset, an
exact partition extent and a FAT32 boot sector with the expected signature,
sector size and hidden-sector count. BIOS uses one active MINIX partition
and its legacy MBR. It rejects a mislabeled or structurally damaged USB
image even with a matching checksum. It does not inspect the complete
filesystem or demonstrate bootability; it never opens or writes a device.
For raw ISO/HDD artifacts, continue to use the checksum-only command
`sh releasetools/verify_minix_artifact.sh IMAGE SHA256SUMS.raw`.

## 2. Write the image to a USB drive

1. Plug in an empty flash drive. Identify it by model and capacity, preferably by comparing the device list before and after plugging it in. On Linux use `lsblk -o NAME,SIZE,MODEL,SERIAL,TRAN,RM,MOUNTPOINTS`; on FreeBSD use `camcontrol devlist` and `geom disk list`; on macOS use `diskutil list external physical`.
2. Unmount any filesystems on the flash drive. In your image writer, select the extracted `.img` and the **whole USB device**, not a partition or a folder on it.
3. Check the target again before confirming. Eject the drive once the write completes. If the host offers to format it afterward, decline.

On Windows, use an image writer that supports writing the raw image as-is; confirm the destination is the flash drive, not the SATA SSD. Use an optical medium or a VM's CD/DVD drive for an ISO.

## 3. First boot: do not install yet

1. Match the boot menu to the actual image. For `minix_x86_usb.img`, choose **UEFI USB** (x64 UEFI, not Legacy/CSM). For the Eee PC 1000H with `minix_x86_usb_bios.img`, choose **Legacy BIOS USB**; do not select UEFI. Neither image establishes 32-bit UEFI support. If firmware rejects the image due to signature verification, use QEMU/OVMF or a build trusted by the platform. The reference build does not add a Secure Boot signature.
2. Wait for `login:` or `minix#`. If prompted, try `root` in the clean installer. Verify keyboard input, not just the visible display:

   ```sh
   id -u
   uname -a
   ```

   Expect UID `0` and a MINIX version string. **Do not run `setup`** for a boot-only test.
3. The unified UEFI image uses the display console by default. To choose serial, press 2 within five seconds at `MINIX console`; unavailable graphics can fall back to serial. A black screen alone does not establish a kernel failure. Emulator results do not prove physical framebuffer or USB HID compatibility.

## 4. Clean installation on a dedicated SATA SSD

Use an already empty disk dedicated to MINIX. Check the controller mode presented by the hardware: the QEMU UEFI SATA path uses AHCI; the experimental Eee BIOS USB profile was tested with an IDE-compatible target. Do not change the controller settings of an existing system without understanding how that affects its boot. The reference QEMU test uses a 4 GiB disk image; this is the test size, not a general hardware minimum.

In MINIX, identify the **whole disk** using the detected capacity and boot messages. A device node under `/dev` does not establish that the disk is present. Drive numbering is not fixed, and confusing `c0d0` with `c0d1` can overwrite the wrong disk. Use only a disposable raw file when testing in a VM.

| Mode | Command, only if `/dev/c0d0` is the verified target | Layout |
| --- | --- | --- |
| Clean UEFI install with MBR | `setup -E /dev/c0d0` | MINIX partition `p0`: `p0s0` is `/`, `p0s1` is `/home`, `p0s2` is `/usr`. `p1` is the EFI system partition. |
| Clean UEFI install with GPT | `setup -G /dev/c0d0` | `p0` is the EFI system partition, `p1` is `/`, `p2` is `/home`, `p3` is `/usr`. |
| Legacy BIOS from BIOS ISO or experimental BIOS USB | `setup` | Follow the installer menus and verify the partition before confirming. |

For a first installation on compatible x64 UEFI hardware, choose the QEMU-tested **UEFI USB to empty MBR SATA disk** route. The Eee PC uses Legacy BIOS: first verify boot and input without installing; do not use the UEFI-only setup modes on it. Its physical installation remains to be qualified. CI #117 also verified both GPT reinstall modes; physical GPT testing remains outstanding. The current GPT installer profile caps the disk at 2³¹−1 512-byte sectors, about 1 TiB; this is not an inherent GPT limit. UEFI can boot from MBR or GPT provided there is a usable EFI system partition.

1. Boot the installation image matching the firmware mode. For the native UEFI routes, substitute the verified whole-disk device in the appropriate command. Do not pass a partition device such as `/dev/c0d0p0s0`.
2. Read the warning, check the target and type the exact device only if it matches. Follow the prompts for sizes and installation sets. If the installer rejects a non-empty or mounted disk, **stop and do not bypass the guard**.
3. After installation, shut down, disconnect the USB drive or detach the ISO and boot the SATA SSD from the firmware boot menu. Booting the installer is not proof of booting the installed system.
4. Log in and run `id -u`, `uname -a` and `mount`. Verify that `/`, `/usr` and `/home` are on the intended disk, not the temporary installer environment. Record whether display and keyboard worked independently.

## 5. Reinstall an existing native UEFI installation

**Back up `/home` and other data to a different drive, even for mode R.** Reinstall is not a general repartitioning or dual-boot mechanism, nor is it a backup. Boot compatible installation media rather than running this procedure from the installed system.

1. Boot from USB or native UEFI installation media. The target must not be mounted. Check its existing layout and the matching CI test result.
2. Run `setup -U /dev/c0d0` only if `c0d0` is the verified existing MINIX disk. The installer checks the layout and native profile. Do not use this to convert MBR to GPT or vice versa.
3. **R** reinstalls the system areas and is intended to keep `/home`; **F** formats `/home` as well. On native GPT, both keep the existing partition geometry. If the installer cannot verify the layout or `/home`, stop rather than choosing F.
4. Boot without the installation medium and check the mounts. Verify that a test file in `/home` survived R or disappeared after F. If the EFI update fails, restoration of the original EFI partition does not restore the system or your data.

The unified installer adds 96 MiB of RAM-root capacity for a full 64 MiB ESP backup and scratch data; this is not a substitute for your own backup on another device. If final target unmount repeatedly reports `Device busy`, setup fails without completing EFI publication. Do not force unmounts.

For a staged physical boot and installation test see [Eee PC QA](EEE1000H-QA.md).
