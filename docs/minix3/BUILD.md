# Build MINIX 3 and create boot images

**English** | [Čeština](BUILD.cs.md)

[README](../../README.md) · [Installation](INSTALL.md) · [Testing](TESTING.md)

## 1. Host and source checkout

The reference host is **Ubuntu 22.04 on amd64**, as used by GitHub Actions. The MINIX target is **i386**. The x64 EFI loader needs a 64-bit host compiler, binutils and GNU-EFI. On FreeBSD, use an Ubuntu VM for the reference procedure. A native FreeBSD build has not been verified here; replacing `apt` with `pkg` is not sufficient because the image scripts also expect GNU tools.

Allow space for the source tree, the adjacent object directory and several large images. Plan for tens of GiB free; this is not a measured minimum. The build downloads dependencies and Binutils source. Use `sudo` only for installing host packages, not to build MINIX.

```bash
sudo apt-get update
sudo apt-get install -y git build-essential bison flex gawk texinfo \
  zlib1g-dev libncurses-dev libgmp-dev libmpfr-dev libmpc-dev libssl-dev \
  python3 perl xz-utils bzip2 qemu-system-x86 qemu-utils gnu-efi ovmf xorriso

mkdir -p "$HOME/src/minix-build"
cd "$HOME/src/minix-build"
git clone https://github.com/lukascernohorsky/minix3_upgrade.git
cd minix3_upgrade
git switch --detach 401ace0f86cfabc7d709392b933dbd2db7086222
git rev-parse HEAD
df -h . ..
```

Run the remaining commands in Bash from the repository root. For a newer build, record the exact revision instead of relying on a moving branch. Keep separate builds in separate parent directories so that they do not share `../obj.i386`. Use a new parent directory for a clean rebuild instead of deleting a directory you have not checked. On a smaller VM, set `JOBS=1`; parallel jobs increase RAM usage.

## 2. Cross-toolchain and release

```bash
set -euo pipefail
export LC_ALL=C TZ=UTC
JOBS=2

sh build.sh -O ../obj.i386 -D ../obj.i386/destdir.i386 \
  -m i386 -j "$JOBS" -U -u -V USE_JEMALLOC=no -V HAVE_GOLD=no tools

TOOLS="$PWD/../obj.i386/tooldir.$(uname -s)-$(uname -r)-$(uname -m)/bin"
test -x "$TOOLS/nbmake"
test -x "$TOOLS/nbmakefs"
"$TOOLS/i586-elf32-minix-clang" --version

# Fetch and prepare Binutils before the parallel release build.
sh external/gpl3/binutils/fetch.sh

sh build.sh -O ../obj.i386 -D ../obj.i386/destdir.i386 \
  -m i386 -j "$JOBS" -U -u -V USE_JEMALLOC=no -V HAVE_GOLD=no release
```

The first build creates tools such as `nbmake` and the target Clang. The release step builds the kernel, userland and installation sets. The target tree is `../obj.i386/destdir.i386`. If you start a fresh shell, set `TOOLS` and `set -euo pipefail` again.

## 3. Legacy BIOS and UEFI images

After a successful release build, run these from the repository root:

```bash
CREATE_IMAGE_ONLY=1 OBJ=../obj.i386 ARCH=i386 IMG=minix_x86.img \
  bash releasetools/x86_hdimage.sh
CREATE_IMAGE_ONLY=1 OBJ=../obj.i386 ARCH=i386 IMG=minix_x86.iso \
  bash releasetools/x86_cdimage.sh

sh releasetools/build_minix_efi.sh "$PWD/bootx64.efi"
CREATE_IMAGE_ONLY=1 OBJ=../obj.i386 ARCH=i386 IMG=minix_x86_uefi.img \
  EFI_SIZE=67108864 EFI_BOOTX64="$PWD/bootx64.efi" \
  bash releasetools/x86_hdimage.sh

sh releasetools/build_minix_uefi_iso.sh minix_x86.iso minix_x86_uefi.iso \
  ../obj.i386/destdir.i386/boot/minix/.temp "$TOOLS/nbmakefs"
```

Build the UEFI ISO before the USB images. The USB builder uses the installation environment from the same release. Do not write the optical ISO directly to a USB drive.

## 4. USB installers

Build the serial variant, the display variant or both. The output `.img` must not already exist. Choose a different name or move the old file first.

```bash
MINIX_EFI_CONSOLE=serial bash releasetools/build_minix_uefi_usb.sh \
  minix_x86_uefi.iso minix_x86_usb.img "$TOOLS"

MINIX_EFI_CONSOLE=display bash releasetools/build_minix_uefi_usb.sh \
  minix_x86_uefi.iso minix_x86_usb_display.img "$TOOLS"
```

The display profile applies both to the installer and to the EFI system partition it installs onto the target disk. The default profile is serial. These commands create files in the workspace; do not point any output at a device under `/dev`.

## 5. Check and package the output

```bash
file bootx64.efi minix_x86.iso minix_x86_uefi.iso
qemu-img info -f raw minix_x86_uefi.img
qemu-img info -f raw minix_x86_usb_display.img
sha256sum minix_x86_usb_display.img > SHA256SUMS.raw
gzip -1 -c minix_x86_usb_display.img > minix_x86_usb_display.img.gz
```

This example covers the display USB image. For other images, use the corresponding filenames in the checksum manifest. Record the commit and where the image came from. A checksum verifies that the file matches the manifest; it does not independently authenticate the publisher. [Test the image in QEMU](TESTING.md) before using it on a physical PC.

Sources: [reference workflow](https://github.com/lukascernohorsky/minix3_upgrade/blob/401ace0f86cfabc7d709392b933dbd2db7086222/.github/workflows/minix-e2e.yml) and [UEFI USB builder](https://github.com/lukascernohorsky/minix3_upgrade/blob/401ace0f86cfabc7d709392b933dbd2db7086222/releasetools/build_minix_uefi_usb.sh).
