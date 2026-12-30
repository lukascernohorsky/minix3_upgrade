# Build MINIX 3 and create boot images

**English** | [Čeština](BUILD.cs.md)

[README](../../README.md) · [Installation](INSTALL.md) · [Testing](TESTING.md)

## Select the target

Use the native NetBSD-style `build.sh -m i386 -a i386` for current
32-bit builds. The [native 64-bit port](ARCHITECTURE.md) is isolated
on `arch/x86_64`; `-m amd64 -a x86_64` remains explicitly unqualified.
A 64-bit EFI loader is not a 64-bit kernel.

## 1. Host and source checkout

The pinned recipe below preserves the earlier verified Ubuntu 22.04 amd64 host as a historical reproduction. For current work select the verified Ubuntu 24.04 workflow and commit linked at the end of the image-build section. The verified i386 GitHub Actions workflow uses **Ubuntu 24.04 LTS on amd64** with matching 4 MiB OVMF firmware. The first attempt on the new host, [CI #107](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51464060550), stopped before building because the reinstall matrix fixture still expected the old OVMF file names. After correcting the fixture, CI #108 passed all 19 jobs on Ubuntu 24.04, including acceptance and packaging. The MINIX target is **i386**. The x64 EFI loader needs a 64-bit host compiler, binutils and GNU-EFI. On FreeBSD, use an Ubuntu VM for the reference procedure. A native FreeBSD build has not been verified here; replacing `apt` with `pkg` is not sufficient because the image scripts also expect GNU tools.

Allow space for the source tree, the adjacent object directory and several large images. Plan for tens of GiB free; this is not a measured minimum. The build downloads dependencies and Binutils and Texinfo sources. The build entry point is shell `build.sh` and native `nbmake`; Python is used by existing test/verification helpers, not to choose the target or orchestrate the OS build. Use `sudo` only for installing host packages, not to build MINIX.

```bash
sudo apt-get update
sudo apt-get install -y git curl build-essential bison flex gawk texinfo \
  zlib1g-dev libncurses-dev libgmp-dev libmpfr-dev libmpc-dev libssl-dev \
  python3 perl xz-utils bzip2 qemu-system-x86 qemu-utils gnu-efi ovmf xorriso

mkdir -p "$HOME/src/minix-build"
cd "$HOME/src/minix-build"
git clone https://github.com/lukascernohorsky/minix3_upgrade.git
cd minix3_upgrade
git switch --detach 6af8c58f98307fc1b381f20e5032209c0ca05d55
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

# Texinfo 4.8: pinned source archive, as in CI #96.
if [ ! -d gnu/dist/texinfo ]; then
  archive=gnu/dist/texinfo-4.8.tar.bz2
  if [ ! -f "$archive" ]; then
    curl --fail --silent --show-error --location --retry 3 \
      https://ftp.gnu.org/gnu/texinfo/texinfo-4.8.tar.bz2 -o "$archive.tmp"
    mv "$archive.tmp" "$archive"
  fi
  printf '%s  %s\n' f6bb61fb9c1d6a65523c786a4a74ab61e455420469e09a86929f2d403d9a21bb "$archive" | sha256sum --strict -c -
  sh gnu/dist/fetch.sh
fi
for source in info/makedoc.c lib/xexit.c lib/xmalloc.c lib/xstrdup.c; do
  test -s "gnu/dist/texinfo/$source"
done

sh build.sh -O ../obj.i386 -D ../obj.i386/destdir.i386 \
  -m i386 -j "$JOBS" -U -u -V USE_JEMALLOC=no -V HAVE_GOLD=no \
  -V CONFIG_SMP=yes -V CONFIG_MAX_CPUS=8 release
```

The SMP flags match extended CI #96. The first build creates tools such as `nbmake` and the target Clang. The release step builds the kernel, userland and installation sets. The target tree is `../obj.i386/destdir.i386`. If you start a fresh shell, set `TOOLS` and `set -euo pipefail` again.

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

## 4. Unified USB installer

CI builds one image for both console modes. The output `.img` must not already exist.

```bash
MINIX_EFI_CONSOLE=auto bash releasetools/build_minix_uefi_usb.sh \
  minix_x86_uefi.iso minix_x86_usb.img "$TOOLS"
```

The default is `auto`: display and keyboard, option 2 in the five-second menu selects serial; an unavailable graphics console falls back to serial. The console profile also applies to the installed disk's EFI partition. Explicit `serial` and `display` remain available for diagnostic builds; do not build a second image for ordinary tests. The builder adds 96 MiB of installer RAM-root capacity for a 64 MiB ESP backup and separate scratch data. USB image size varies with the release contents. Never use a device under `/dev` as an output file.

### Experimental Legacy BIOS USB installer

The Eee PC 1000H requires a different, Legacy BIOS USB image. Use the
#117 source revision and its verified workflow (linked below), not the
older pinned historical checkout above. From its completed i386 release,
with `TOOLS` set to the matching cross-toolchain:

```bash
CREATE_IMAGE_ONLY=1 OBJ=../obj.i386 ARCH=i386 IMG=minix_x86_usb_bios.img \
  CROSS_TOOLS="$TOOLS" bash releasetools/x86_usbimage.sh
```

[CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036) verified the separate Atom N270/2 GiB BIOS USB
installation and installed IDE boot in QEMU; the physical machine and
native USB drivers are still unqualified. See [Eee PC](EEE1000H.md)
and [installation](INSTALL.md). Do not use the UEFI image on Legacy BIOS.

## 5. Check and package the output

```bash
file bootx64.efi minix_x86.iso minix_x86_uefi.iso
qemu-img info -f raw minix_x86_uefi.img
qemu-img info -f raw minix_x86_usb.img
sha256sum minix_x86_usb.img > SHA256SUMS.raw
gzip -1 -c minix_x86_usb.img > minix_x86_usb.img.gz
```

This example covers the unified USB image. For other images, use the corresponding filenames in the checksum manifest. Record the commit and where the image came from. A checksum verifies that the file matches the manifest; it does not independently authenticate the publisher. [Test the image in QEMU](TESTING.md) before using it on a physical PC.

Sources: [reference workflow](https://github.com/lukascernohorsky/minix3_upgrade/blob/6af8c58f98307fc1b381f20e5032209c0ca05d55/.github/workflows/minix-e2e.yml) and [UEFI USB builder](https://github.com/lukascernohorsky/minix3_upgrade/blob/6af8c58f98307fc1b381f20e5032209c0ca05d55/releasetools/build_minix_uefi_usb.sh).


Latest fully verified i386 checkpoint as of 26 December 2026: [CI #117](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/51951710036), commit `d09b02788905222dfb03b734664ea35222aa2b03`, stable branch `stable/ci-2026-12-26-117`. The historical recipe above retains its original pinned Ubuntu 22.04 snapshot; for a current Ubuntu 24.04 build use the [verified workflow](https://github.com/lukascernohorsky/minix3_upgrade/blob/d09b02788905222dfb03b734664ea35222aa2b03/.github/workflows/minix-e2e.yml). It uses the same shell `build.sh` i386 tools/release entry points. Debian and FreeBSD host-build lanes below remain opt-in, not part of the 19-job reference run.

## Experimental native FreeBSD host build

The independent FreeBSD 15.2-RELEASE amd64 host test targets MINIX i386, not
FreeBSD binaries or an amd64 MINIX release. On a disposable native
FreeBSD checkout, install candidate prerequisites with `pkg`:

```sh
pkg install bash curl gmake bison flex gawk texinfo gmp mpfr mpc binutils perl5 git
```

As a regular user, run one of these increasingly expensive stages:

```sh
sh releasetools/test_freebsd_host_build.sh preflight
sh releasetools/test_freebsd_host_build.sh bootstrap
sh releasetools/test_freebsd_host_build.sh tools
sh releasetools/test_freebsd_host_build.sh release
```

Preflight builds and runs native C/C++ programs and checks ELF64, shell and the executable temporary work directory. Bootstrap builds native nbmake and checks the i386 wrapper. Tools
also builds the actual cross-toolchain and compiles a target ELF32 object.
Release additionally builds and checks the i386 kernel, /bin/sh and
release sets; it does not create boot images or start a MINIX guest.
Temporary build output is isolated and removed. Tools and release prepare
the Binutils and Texinfo source trees before the first cross-tool build.
On a clean checkout the pinned SHA256 of each archive is verified before
extraction; already prepared source trees are checked structurally.
Preflight and bootstrap do not fetch archives. A separate writable
build root may be set with `MINIX_FREEBSD_WORK_ROOT`.

GitHub Actions has an independent FreeBSD-host lane on `test/freebsd-host`
with the explicit commit marker `[minix-freebsd]` (tools stage only).
Ordinary draft and master pushes do not run it. Once the workflow is
present on the default branch, it can also be manually dispatched with
preflight, bootstrap, tools or release. It uses the already pinned
[FreeBSD VM action](https://github.com/vmactions/freebsd-vm/blob/ce0e1b31d546d0c27ad43c9ec18f10bca2487915/action.yml);
see the [FreeBSD package handbook](https://docs.freebsd.org/en/books/handbook/ports/)
for host package setup. Native FreeBSD build success is not claimed
until actual CI completes. Ubuntu 24.04 remains the qualified reference.

## Experimental Debian 13 host build

The independent Debian 13 amd64 userspace lane targets MINIX i386. In CI
it runs in the official Debian container on an Ubuntu runner with a
shared Linux kernel. It is not a Debian VM, a guest boot or an amd64
MINIX release. On a disposable Debian checkout, install:

```sh
sudo apt-get update
sudo apt-get install -y git ca-certificates curl build-essential bison flex gawk texinfo zlib1g-dev libncurses-dev libgmp-dev libmpfr-dev libmpc-dev libssl-dev perl xz-utils bzip2 binutils file
```

As a regular user run the same four stages as for FreeBSD:

```sh
sh releasetools/test_debian_host_build.sh preflight
sh releasetools/test_debian_host_build.sh bootstrap
sh releasetools/test_debian_host_build.sh tools
sh releasetools/test_debian_host_build.sh release
```

Preflight qualifies the default native C/C++ compilers and their executable outputs, not the MINIX target. Bootstrap checks native C and ELF64 nbmake, while tools and release also check C++.

The shared shell implementation uses unique temporary output; optionally
set `MINIX_DEBIAN_WORK_ROOT`. Tools and release prepare and validate source
archives before building the cross-toolchain; preflight and bootstrap
do not fetch source archives. A push to `test/debian-host` needs the explicit
`[minix-debian]` marker and defaults to tools. Manual scope selection is
available once the workflow is on the default branch. Ordinary draft and
master pushes do not launch this lane. Debian 13 bootstrap is a separate
gate; tools and release require actual qualification. Ubuntu 24.04 remains
the qualified full build and boot reference.

**FreeBSD test baseline:** the native host checks require running kernel and
installed userland at 15.2-RELEASE or a later RELEASE (patch levels allowed).
Both actual `freebsd-version` commands must succeed before testing.
STABLE/CURRENT, prereleases and older releases do not qualify. Upstream
[vmactions v1.6.1](https://github.com/vmactions/freebsd-vm/releases/tag/v1.6.1)
supports 15.2; this project's updated host lane still requires execution.

## Experimental native x86 cross-toolchain qualification

On the AMD64 development candidate, the single build entry point now also
offers a deliberately separate **toolchain qualification**, not a release:
```sh
# Use the already downloaded, pinned Binutils 2.23.2 source archive.
MINIX_BINUTILS_ARCHIVE=/absolute/path/binutils-2.23.2.tar.bz2 \
  sh build.sh -m amd64 -a x86_64 -O ../new-minix-toolchain -j 4 amd64-toolchain
```
The output's parent must exist and the output itself must not exist. The
script verifies the archive SHA-256, bootstraps the in-tree nbmake,
builds the MINIX-target Binutils pair, builds the actual in-tree Clang,
and requires the native component/archive checks. It does not download
sources, install software on the host or execute target programs. The
compiler is common to both IPC profiles; the native archive qualification
checks ELF32 and ELF64/IPC56 and IPC120 independently, using 56 as the
entry-point default. A verified host LLVM directory can optionally be
provided as `X86_LLVM_COMPARE_BIN` for independent comparison. FreeBSD
requires 15.2-RELEASE or later and GNU make for Binutils; native FreeBSD
qualification remains separate.

This operation does **not** release the ordinary AMD64 `tools`, `build`,
`release` or `target-check` gate. The production VM live-update path and
full installation/reboot still require qualification. CI #43 passed both
isolated QEMU login/shell profiles, which is not an installation image.

The strict host archive lane also checks native signed/unsigned scheduler
fields, and requires the AMD64 diagnostic object to retain only its
immediate-caller report, without a historical `get_bp` frame-chain import.
The i386 diagnostic contract is unchanged.

The updated host compatibility preflight requires the real installed
13-member AMD64 libmthread archive (including its native cooperative
context and assembly switch), plus the unchanged 11-member i386 archive.
It checks native symbol closure without requiring the obsolete libc
context-switch imports or executing target contexts. The relocated
partial SDK checks the exact byte and link inventory: 715 regular
headers for ELF32, 676 for ELF64, and 18 relative links each. This still
does not qualify a complete target release or all service drivers.
Both aggregate archive lanes require the current 15 exported VM core
functions; the component test compares their exact names and imports.

[Toolchain CI #2](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52701412357)
built the actual MINIX Clang and passed its ELF32 IPC header check.
The ELF64 header then failed on the legacy compiler's strict
missing-field-initializers diagnostic in the existing RS/VM wire encoder.
All members now have explicit initializers; the wire layout and validation
are unchanged. The local fixture also verifies zero reserved bytes after
reuse of a dirty record, and unchanged output on rejected input. The
actual in-tree compiler must pass the complete native gate before this
qualification can be declared successful.

[Toolchain CI #3](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52706031169)
then passed the actual in-tree compiler's ELF64 IPC56 header and all
eight AHCI object checks. It exposed the same old-Clang diagnostic in
the native kernel fork message initializer. The matching native kernel,
VM and VFS local aggregate initializers now use explicit byte clearing,
and two native bookkeeping helpers initialize every named member.
IPC fields, data-model sizes, lifecycles, authorizations and validation
remain unchanged. This is a compiler-compatibility correction, not
evidence of a completed toolchain or disk installation.

[Toolchain CI #4](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52709276303)
passed the native header, storage and numerous VM/kernel object checks,
then rejected the explicit FXSAVE64/FXRSTOR64 mnemonics in the production
context implementation. The context now uses the same fixed REX.W
encodings previously verified for the assembly primitives, with a fixed
RDI memory operand and the complete compiler memory constraint. The
native archive check verifies all four actual production instructions;
no FPU ownership, MXCSR validation or context policy is changed.
Full cross-toolchain and disk-install qualification remain separate.

[Toolchain CI #5](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52717259373)
passed the complete actual cross-compiler and production archive
qualification. [Runcom CI #45](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52717259255)
also reached the real login shell for both IPC profiles.

The next storage prerequisite shares the historical AMD/Intel/SiS/VIA PCI
register definitions across x86 while preserving the original values and
i386 include paths. The actual NetBSD libpci public header is installed
through its existing recipe. The PCI service now has one ACL table
definition rather than two, and the existing 32-bit physical offset is
converted through uintptr_t without changing the map request ABI or
granting additional access. The production NBMake test compiles all seven
PCI objects (including both imported NetBSD units), links them into one
relocatable object with one ACL table, and retains genuine system imports.
The i386/AMD64 and UP/SMP tests do not activate PCI, issue hardware
commands, or qualify disk I/O, installation, or release images.

AMD64 also provides the missing native condition-polling helper through
the ordinary kernel uptime and GET_HZ, using conservative rounded,
wrap-safe tick deadlines. A zero timeout still checks once; unavailable
or invalid clock calibration ends the poll rather than inventing time.
There is no new TSC calibration or additional hardware permission. The
runcom build now additionally links real static PCI and AHCI executables
using the production library order (including libacpi, libchardriver,
libblockdriver, libsys and the existing partial target libc/CSU). Both
ELF64 profiles must link without strong imports. These devices are not
started or added to the existing boot plan; actual SATA I/O and native
release qualification are still separate milestones.

[Runcom CI #46](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52722887411)
passed both IPC profiles, including the static PCI/AHCI link gate.
[Toolchain CI #6](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52722887440)
passed the native header check and began compiling the new real PCI
object set, but the historical Clang required a previous prototype for
the freestanding service entry point. PCI now explicitly declares
`int main(void)`; the warning remains enabled and the service ABI and
behavior are unchanged.
The source audit also found undeclared entry points in the existing
AMD64 boot services and the next ACPI/AHCI storage services. These now
have explicit matching prototypes too; the AHCI object gate explicitly
enables missing-prototype diagnostics. Hosted programs and unqualified
drivers are not represented as freestanding-compiler-qualified.

### ACPICA target-width qualification (2026-12-30)

[Runcom CI #47](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52727391701)
and [toolchain CI #7](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52727391722)
passed after the entry-point declaration corrections. The next storage
prerequisite is the existing Intel ACPICA-derived driver. Its MINIX
platform adaptation used a hard-coded 32-bit machine width; the native
size, integer and physical address types must match the actual target.
MINIX target selection now precedes build-host compatibility macros,
AMD64 selects the existing ACPICA native 64-bit arithmetic path, i386
retains its legacy path, and the OSL include order avoids duplicate
boolean definitions. No hardware authorization or startup policy changes.

`releasetools/test_x86_native_acpica.sh NBMAKE STAGED_HEADERS` builds all
151 production translation units, verifies the ELF class and machine,
checks native widths and the fixed firmware header layout, and combines
all objects into a relocatable object. Only the pure native integer math
is executed in the host-model lane. Both IPC profiles are tested by the
aggregate host and native archive gates. This is compile/link evidence,
not proof of live ACPI tables, firmware operation, PCI or SATA access;
ACPI activation remains disabled pending separate lifecycle and access
policy qualification. These dated changes to the existing ACPICA-derived
MINIX adaptation are not a replacement of upstream ACPICA.

[Runcom CI #48](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52736774948)
passed both profiles, including the native login shell in CPL3.
[Toolchain CI #8](https://github.com/lukascernohorsky/minix3_upgrade/actions/runs/52736774901)
reached the complete ACPICA object gate, where the historical Clang rejected
an abbreviated aggregate zero initializer in the PCI routing callback.
The named zero initializer preserves the existing state and routing behavior.
The source audit also found the corresponding battery metadata initializer;
it now names the existing zero-valued unknown unit. The ACPICA object gate
explicitly retains missing-field diagnostics. This is a compilation fix,
not activation of ACPI, PCI or disk functionality.
