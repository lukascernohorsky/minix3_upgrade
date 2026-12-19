# Install MINIX 3

**English** | [Čeština](INSTALL.cs.md)

[README](../../README.md) · [Build](BUILD.md) · [Troubleshooting](TROUBLESHOOTING.md)

> **Two different write targets.** Creating the installer overwrites the USB drive. Installing MINIX overwrites the selected SSD. Verify both devices separately, back up your data and disconnect unrelated internal and external drives if possible. Use neither a production SSD nor a drive containing another operating system.

## 1. Download and verify the image

Open **Artifacts** on a completed [GitHub Actions run](https://github.com/lukascernohorsky/minix3_upgrade/actions). For a physical x64 UEFI PC choose `minix-usb-display-image`; for a serial-console VM choose `minix-usb-install-image`. For optical media, look in `minix-images` for `minix_x86_uefi.iso` (UEFI) or `minix_x86.iso` (Legacy BIOS). Contents vary by run. The [CI #70 display USB artifact](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/50340264769/artifacts/17249430994) is an example, not the result of the full GPT suite.

Extract the downloaded ZIP and decompress the image if it ends in `.gz`. If you already have the raw `.img` or `.iso`, skip decompression. Renaming `.iso` to `.img` does not convert it.

```sh
gzip -dc minix_x86_usb_display.img.gz > minix_x86_usb_display.img
```

Compare the SHA-256 of the extracted file with the matching line in `SHA256SUMS.raw`. GitHub may show a different checksum for the enclosing ZIP.

```sh
# Linux:
sha256sum minix_x86_usb_display.img
# FreeBSD:
sha256 minix_x86_usb_display.img
# macOS:
shasum -a 256 minix_x86_usb_display.img
```

Do not use the image if the checksums differ or its originating run is unknown.

## 2. Write the image to a USB drive

1. Plug in an empty flash drive. Identify it by model and capacity, preferably by comparing the device list before and after plugging it in. On Linux use `lsblk -o NAME,SIZE,MODEL,SERIAL,TRAN,RM,MOUNTPOINTS`; on FreeBSD use `camcontrol devlist` and `geom disk list`; on macOS use `diskutil list external physical`.
2. Unmount any filesystems on the flash drive. In your image writer, select the extracted `.img` and the **whole USB device**, not a partition or a folder on it.
3. Check the target again before confirming. Eject the drive once the write completes. If the host offers to format it afterward, decline.

On Windows, use an image writer that supports writing the raw image as-is; confirm the destination is the flash drive, not the SATA SSD. Use an optical medium or a VM's CD/DVD drive for an ISO.

## 3. First boot: do not install yet

1. Choose **UEFI USB** in the firmware boot menu, not Legacy or CSM. The USB image targets x64 UEFI; this procedure does not cover 32-bit UEFI. If firmware rejects the image due to signature verification, use QEMU/OVMF or a build trusted by the platform. The reference build does not add a Secure Boot signature.
2. Wait for `login:` or `minix#`. If prompted, try `root` in the clean installer. Verify keyboard input, not just the visible display:

   ```sh
   id -u
   uname -a
   ```

   Expect UID `0` and a MINIX version string. **Do not run `setup`** for a boot-only test.
3. A black screen may mean you used the serial image on a machine without an accessible serial console. Emulator results do not establish that the physical keyboard, USB HID or display framebuffer works.

## 4. Clean installation on a dedicated SATA SSD

Use an already empty disk dedicated to MINIX. Check that the hardware presents the controller as SATA/AHCI. Do not change the controller settings of an existing system without understanding how that affects its boot. The reference QEMU test uses a 4 GiB disk image; this is the test size, not a general hardware minimum.

In MINIX, identify the **whole disk** using the detected capacity and boot messages. A device node under `/dev` does not establish that the disk is present. Drive numbering is not fixed, and confusing `c0d0` with `c0d1` can overwrite the wrong disk. Use only a disposable raw file when testing in a VM.

| Mode | Command, only if `/dev/c0d0` is the verified target | Layout |
| --- | --- | --- |
| Clean UEFI install with MBR | `setup -E /dev/c0d0` | MINIX partition `p0`: `p0s0` is `/`, `p0s1` is `/home`, `p0s2` is `/usr`. `p1` is the EFI system partition. |
| Clean UEFI install with GPT | `setup -G /dev/c0d0` | `p0` is the EFI system partition, `p1` is `/`, `p2` is `/home`, `p3` is `/usr`. |
| Legacy BIOS from BIOS ISO | `setup` | Follow the installer menus and verify the partition before confirming. |

For a first hardware test, choose the previously tested **UEFI USB to empty MBR SATA disk** route. Test GPT after checking the corresponding CI result. The current GPT installer profile caps the disk at 2³¹−1 512-byte sectors, about 1 TiB; this is not an inherent GPT limit. UEFI can boot from MBR or GPT provided there is a usable EFI system partition.

1. Boot the display USB image. Substitute the verified whole-disk device in the appropriate command. Do not pass a partition device such as `/dev/c0d0p0s0`.
2. Read the warning, check the target and type the exact device only if it matches. Follow the prompts for sizes and installation sets. If the installer rejects a non-empty or mounted disk, **stop and do not bypass the guard**.
3. After installation, shut down, disconnect the USB drive or detach the ISO and boot the SATA SSD from the firmware boot menu. Booting the installer is not proof of booting the installed system.
4. Log in and run `id -u`, `uname -a` and `mount`. Verify that `/`, `/usr` and `/home` are on the intended disk, not the temporary installer environment. Record whether display and keyboard worked independently.

## 5. Reinstall an existing native UEFI installation

**Back up `/home` and other data to a different drive, even for mode R.** Reinstall is not a general repartitioning or dual-boot mechanism, nor is it a backup. Boot compatible installation media rather than running this procedure from the installed system.

1. Boot from USB or native UEFI installation media. The target must not be mounted. Check its existing layout and the matching CI test result.
2. Run `setup -U /dev/c0d0` only if `c0d0` is the verified existing MINIX disk. The installer checks the layout and native profile. Do not use this to convert MBR to GPT or vice versa.
3. **R** reinstalls the system areas and is intended to keep `/home`; **F** formats `/home` as well. On native GPT, both keep the existing partition geometry. If the installer cannot verify the layout or `/home`, stop rather than choosing F.
4. Boot without the installation medium and check the mounts. Verify that a test file in `/home` survived R or disappeared after F. If the EFI update fails, restoration of the original EFI partition does not restore the system or your data.
