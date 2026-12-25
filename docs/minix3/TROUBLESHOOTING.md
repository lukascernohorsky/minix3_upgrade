# Troubleshoot builds, boot and installation

**English** | [Čeština](TROUBLESHOOTING.cs.md)

[README](../../README.md) · [Build](BUILD.md) · [Installation](INSTALL.md) · [Testing](TESTING.md)

Start by identifying the failing phase: **build → image creation → firmware → bootloader → kernel → installer → first SSD boot → programs in the installed system**. Record the first unexpected result before changing anything else.

## Build and media creation

| Symptom | What to check |
| --- | --- |
| `nbmake` or `nbmakefs` is missing | Check whether the `tools` target completed and whether `TOOLS` points to the i386 toolchain built for this host. |
| Binutils fails to build | Run `external/gpl3/binutils/fetch.sh` before the parallel release build. Look for the first error rather than the final `make` message. |
| EFI headers or `crt0-efi-x86_64.o` are missing | Check GNU-EFI and the amd64 host. For non-standard layouts the build script accepts `EFI_INCLUDEDIR` and `EFI_LIBDIR`. |
| Build stops without a clear compiler error | Check available disk space and RAM, including whether the host killed a process due to memory pressure. Try `JOBS=1` or a new clean build directory. |
| USB builder exits immediately | For the UEFI USB builder, check the matching UEFI ISO, cross-tools and output directory. The separate BIOS USB builder instead uses the completed release tree and cross-tools. The output `.img` must not exist yet. Do not substitute an ISO built from a different revision. |
| Flash drive does not appear in the boot menu | Check that you verified the raw USB image and wrote it to the whole device. A ZIP, gzip file or optical ISO is not the extracted raw USB image. |

## CI and firmware selection

- On Ubuntu 24.04, the verified i386 workflow uses `/usr/share/OVMF/OVMF_CODE_4M.fd` with `/usr/share/OVMF/OVMF_VARS_4M.fd`. A matched pair is essential. CI #107 failed before building because the reinstall matrix fixture expected the old names; this is not evidence of an OS boot failure. CI #108 passed all 19 jobs after fixing the stale fixture; [CI #109](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51661558606) also passed all 19 jobs and was the previous stable/master reference. CI #110 now supersedes it (19/19).
- A queued, skipped or cancelled job is not a successful runtime test. Check the first failing step and the final acceptance and packaging jobs before publishing a stable checkpoint.

## Boot and installation

| Symptom | What to check |
| --- | --- |
| Firmware rejects the EFI image | Check for x64 UEFI and verify the image's origin and integrity. The USB profile contains `EFI/BOOT/BOOTX64.EFI` in a FAT32 ESP and does not boot in Legacy BIOS mode. For signature verification errors, use QEMU or a compatible build trusted by the platform. |
| Black screen | The unified USB image defaults to display; option 2 selects serial. Record the last visible message, firmware USB selection and any fallback to serial. QEMU does not replace physical testing. |
| Prompt is visible but the keyboard does not work | Record the keyboard type and connection. QEMU confirms emulated input. This symptom alone does not establish a disk or kernel boot failure. |
| Installer looks for a CD | Confirm that you booted the RAM-root USB `.img`, not an optical ISO written to USB. Use the ISO in a real or virtual optical drive. |
| Target missing or `Device not configured` | Check SATA/AHCI and identify the correct whole disk. In native MBR, `/dev/c0d0p0s0` is the **root subpartition**, not the SSD. GPT root is `p1`. Do not reuse a disk number from another machine. |
| Root fails to mount during installation | Capture all output starting with target selection. Check whether MBR or GPT was selected, the actual partition layout and whether the installer finished creating partitions. Do not format or repair a device identified only by guessing its name. |
| Installer boots again after installation | Shut down, remove USB and ISO, choose SATA in the firmware boot menu and start again. If boot fails only after removing the media, capture logs from that second boot. |
| ACPI or RTC errors | Record the exact messages, firmware or hypervisor version, and commit. A date fallback or RTC warning does not by itself explain later failures; check whether MINIX reaches login. |
| Reinstall rejects the layout or fails to update EFI | Stop and back up before repeating anything. The original EFI partition may have been restored, but that does not restore `/`, `/usr` or data deleted by mode F. |

## Recent regression checks

| Symptom | What to check |
| --- | --- |
| Missing `makedoc` or Texinfo sources | A restored toolchain cache does not restore Texinfo 4.8 sources; see [build](BUILD.md). |
| `Probing for disks` or IDE timeout | Record the IDE/ATAPI port, boot output and QMP diagnostics in QEMU. CI #96 tested corrected absent-device detection and timeout propagation; similar symptoms can have other causes. |
| Installer `No space left on device` | Check for the current unified installer with expanded RAM-root; a larger SSD alone cannot solve older RAM-root exhaustion. |
| `umount: Device busy` during reinstall | Capture the target device and mount listing. The installer uses bounded retries and does not complete EFI publication on persistent failure. Do not force unmounts. |
| EAGAIN reading /dev/urandom after service restart | Verify the actual restart and entropy collection. Do not lower the threshold or inject fake entropy to make a test pass. |

## What to attach to a report

- Commit SHA or a link to the specific Actions run, image filename and SHA-256 of the extracted image.
- QEMU and OVMF versions, or physical machine model and firmware version. Include UEFI/BIOS, SATA/AHCI, RAM size, MBR/GPT and the USB or ISO image used.
- Exact phase, command, status and first error. Attach a boot screenshot or serial log; for CI, link to the failing step and include the relevant excerpt from `minix-build-diagnostics` or the appropriate per-lane `minix-*-diagnostics`.
- If you reach a prompt, include `uname -a`, `id -u` and `mount` after SSD boot. For a reinstall, report R or F and whether the test file in `/home` survived. Do not publish sensitive console data or backup contents.
