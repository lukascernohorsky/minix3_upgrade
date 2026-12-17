#!/usr/bin/env python3
"""Stage a native EFI boot tree. PE validation is not a bootability test."""

import argparse
from pathlib import Path
import shutil
import struct
import sys

MODULES = (
    "mod01_ds", "mod02_rs", "mod03_pm", "mod04_sched",
    "mod05_vfs", "mod06_memory", "mod07_tty", "mod08_mib",
    "mod09_vm", "mod10_pfs", "mod11_mfs", "mod12_init",
)
PAYLOAD = ("kernel",) + MODULES
BOOT = "esp:/boot/minix_default/"


def validate_efi(path, machine, magic):
    with path.open("rb") as f:
        dos = f.read(64)
        if len(dos) != 64 or dos[:2] != b"MZ":
            raise ValueError(f"{path}: missing DOS/PE header")
        offset = struct.unpack_from("<I", dos, 60)[0]
        if offset < 64 or offset > path.stat().st_size - 24:
            raise ValueError(f"{path}: invalid PE header offset")
        f.seek(offset)
        pe = f.read(24)
        if pe[:4] != b"PE\0\0":
            raise ValueError(f"{path}: missing PE signature")
        found = struct.unpack_from("<H", pe, 4)[0]
        size = struct.unpack_from("<H", pe, 20)[0]
        optional = f.read(size)
        if found != machine or len(optional) != size or size < 70:
            raise ValueError(f"{path}: wrong machine or truncated PE header")
        if struct.unpack_from("<H", optional, 0)[0] != magic:
            raise ValueError(f"{path}: wrong PE optional header")
        if struct.unpack_from("<H", optional, 68)[0] != 10:
            raise ValueError(f"{path}: not an EFI application")


def stage(output, kernel_dir, bootx64=None, bootia32=None, profile="hdd"):
    profiles = {
        "hdd": "rootdevname=c0d0p0",
        "cd": "bootcd=1 cdproberoot=1",
        "installed": "rootdevname=c0d0p0s0",
        "usb": "bootramdisk=1 ahci=yes",
    }
    if profile not in profiles:
        raise ValueError(f"Unknown EFI profile: {profile}")
    bootargs = profiles[profile]
    loaders = [(bootx64, "BOOTX64.EFI", 0x8664, 0x20B),
               (bootia32, "BOOTIA32.EFI", 0x014C, 0x10B)]
    loaders = [item for item in loaders if item[0] is not None]
    if not loaders:
        raise ValueError("No native EFI loader supplied; build efiboot first")
    for path, _, machine, magic in loaders:
        validate_efi(path, machine, magic)
    for name in PAYLOAD:
        path = kernel_dir / name
        if not path.is_file() or not path.stat().st_size:
            raise ValueError(f"Missing or empty MINIX boot payload: {path}")

    # Do not silently overwrite an earlier boot tree.
    output.mkdir()
    try:
        fallback = output / "EFI" / "BOOT"
        config = output / "EFI" / "NetBSD"
        payload = output / "boot" / "minix_default"
        for directory in (fallback, config, payload):
            directory.mkdir(parents=True)
        for path, name, _, _ in loaders:
            shutil.copyfile(path, fallback / name)
        for name in PAYLOAD:
            shutil.copyfile(kernel_dir / name, payload / name)
        lines = [
            "banner=MINIX 3 native UEFI (experimental)",
            "timeout=5", "default=1",
            f"menu=Start MINIX 3:multiboot {BOOT}kernel {bootargs}",
            f"menu=Start MINIX 3 (serial):multiboot {BOOT}kernel {bootargs} cttyline=0 ttybaud=115200 console=tty00 consdev=com0",
            "menu=Drop to boot prompt:prompt",
        ] + [f"load={BOOT}{name}" for name in MODULES]
        (config / "boot.cfg").write_text("\n".join(lines) + "\n", encoding="ascii")
    except BaseException:
        shutil.rmtree(output)
        raise


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--kernel-dir", type=Path, required=True)
    parser.add_argument("--bootx64", type=Path)
    parser.add_argument("--bootia32", type=Path)
    parser.add_argument("--profile", choices=("hdd", "cd", "installed", "usb"), default="hdd")
    args = parser.parse_args()
    try:
        stage(args.output, args.kernel_dir, args.bootx64, args.bootia32, args.profile)
    except (OSError, ValueError) as error:
        print(f"prepare_esp: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
