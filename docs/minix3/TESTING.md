# Test in QEMU and GitHub Actions

**English** | [Čeština](TESTING.cs.md)

[README](../../README.md) · [Build](BUILD.md) · [Installation](INSTALL.md) · [Troubleshooting](TROUBLESHOOTING.md)

Verify boot from the actual image. To prove installation works, start with a blank virtual disk, install the system, then start a new VM without installation media. Do not pass QEMU's `-kernel` option: it bypasses the bootloader being tested.

## Prepare the host

Run the commands in Bash from the repository root with images from the same build. Extract and verify any downloaded artifacts first. The reference commands use QEMU on Ubuntu. Elsewhere, substitute a matching OVMF CODE/VARS pair of the same firmware variant and size. Do not copy VARS from a running VM or point QEMU at the master VARS template for writes.

```bash
set -euo pipefail
export LC_ALL=C TZ=UTC
work=$(mktemp -d)
echo "Test results: $work"
fw_code=/usr/share/OVMF/OVMF_CODE.fd
fw_vars=/usr/share/OVMF/OVMF_VARS.fd
test -r "$fw_code"
test -r "$fw_vars"
```

Keep the temporary directory until you have reviewed the logs. Remove only that exact test directory when finished.

## 1. Boot the BIOS and UEFI images

```bash
MINIX_BOOT_JOBS=1 python3 releasetools/test_minix_bios.py

cp "$fw_vars" "$work/hdd-vars.fd"
python3 releasetools/test_minix_uefi.py minix_x86_uefi.img \
  "$fw_code" "$work/hdd-vars.fd" "$work/uefi-hdd"

cp "$fw_vars" "$work/cd-vars.fd"
python3 releasetools/test_minix_uefi.py --cdrom minix_x86_uefi.iso \
  "$fw_code" "$work/cd-vars.fd" "$work/uefi-cd"
```

The UEFI harness expects the serial profile produced by the default build. To require the same ACPI handoff and RTC checks as the current workflow, set `export MINIX_REQUIRE_UEFI_ACPI=1 MINIX_REQUIRE_RTC=1` before running the harness. Run this additional check for actual UEFI installation from ISO and installer safeguards:

```bash
mkdir -p "$work/cd-install"
TMPDIR="$work" bash releasetools/ci_test_minix_uefi_install.sh \
  minix_x86_uefi.iso "$fw_code" "$fw_vars" "$work/cd-install"
```

## 2. Clean USB-to-SATA/AHCI installation

The serial USB image lets the test harness drive the interactive installer. The target must be a new 4 GiB raw file, not a physical device. The harness installs without a CD, then starts MINIX from the resulting disk alone.

```bash
truncate -s 4G "$work/sata.img"
cp "$fw_vars" "$work/install-vars.fd"
python3 releasetools/test_minix_uefi.py \
  --install-to "$work/sata.img" --usb-install minix_x86_usb.img \
  "$fw_code" "$work/install-vars.fd" "$work/usb-install"

cp "$fw_vars" "$work/installed-vars.fd"
python3 releasetools/test_minix_uefi.py --installed --ahci "$work/sata.img" \
  "$fw_code" "$work/installed-vars.fd" "$work/installed-ahci"
```

`--installed --ahci` checks login and the installed environment, including POSIX tests. For a separate clean GPT test, create a **different** blank file and add `--gpt` to both the installation command and the subsequent installed-boot command. `--storage-only` runs narrower storage checks and does not replace the POSIX suite.

### Display console

```bash
cp "$fw_vars" "$work/display-vars.fd"
python3 releasetools/test_minix_uefi_display.py minix_x86_usb_display.img \
  "$fw_code" "$work/display-vars.fd" "$work/usb-display"
```

This checks visible boot and emulated keyboard input. CI also checks the display profile on a disposable installed SATA disk using the EFI partition embedded in the same USB image and the harness's `--replace-test-esp` option. It does not prove that a laptop's built-in keyboard or a physical USB HID device works.

## 3. Reinstall and boot with the disk moved

Each command creates **its own** disposable disk, performs an initial installation and boot, reinstalls, and boots again after moving the disk. Do not run these tests on physical storage. The harness makes its own copies of the OVMF VARS template.

```bash
TMPDIR="$work" python3 releasetools/test_minix_uefi.py \
  --reinstall minix_x86_usb.img "$fw_code" "$fw_vars" "$work/mbr-reinstall"

TMPDIR="$work" python3 releasetools/test_minix_uefi.py \
  --gpt --reinstall minix_x86_usb.img "$fw_code" "$fw_vars" "$work/gpt-reinstall-R"

TMPDIR="$work" python3 releasetools/test_minix_uefi.py \
  --gpt --reinstall --full-reinstall minix_x86_usb.img \
  "$fw_code" "$fw_vars" "$work/gpt-reinstall-F"
```

The first command tests MBR; the second tests GPT preserving `/home`; the third tests GPT formatting `/home`. These commands reinstall the same build. To test upgrades between two actual builds, supply an older compatible USB image through `--upgrade-from` with `--reinstall`.

## 4. Isolate runtime failures

If boot succeeds but `cc`, `ldd` or memory-management tests fail, run a targeted check on the installed SATA image:

```bash
cp "$fw_vars" "$work/runtime-vars.fd"
python3 releasetools/test_minix_uefi.py --installed --ahci \
  --runtime-check cc-version --runtime-memory 2048 "$work/sata.img" \
  "$fw_code" "$work/runtime-vars.fd" "$work/cc-version"
```

The full workflow also checks `ldd-cc`, `compile-run`, `isolation`, `vm-prefix`, `vm-range` and `vm-unmap-ownership`. Use a fresh VARS copy and log directory for each run. These checks do not replace installation, boot or display tests.

## 5. Read the GitHub Actions results

- The [pinned workflow](https://github.com/lukascernohorsky/minix3_upgrade/blob/401ace0f86cfabc7d709392b933dbd2db7086222/.github/workflows/minix-e2e.yml) enables the full suite on `test/full-e2e`. When this version is available for manual dispatch, `full=true` also enables it. Ordinary branches may run a different set of checks. GitHub's manual dispatch UI depends on whether the workflow is on the default branch.
- In the [reference full-suite run #74](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/50528701384/job/155910086454), acceptance requires separate passing results for BIOS/UEFI/CD and installation, USB-to-SATA and boot without the installer including console and runtime checks, MBR reinstall, GPT R, and GPT F. The gate **Require every full-suite test to pass** must pass. A skipped step is not a pass.
- The `minix-build-diagnostics` artifact contains build logs, boot and console output, and test diagnostics. Record the first failing step, revision, scenario and output. A pass on one revision or storage controller does not apply to another.
- On actual hardware, check each phase separately: boot from USB without installing, display, keyboard, SATA SSD detection, installation, and boot without the installer.
