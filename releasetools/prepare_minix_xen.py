#!/usr/bin/env python3
"""Prepare a private Xen HVM test copy and xl.cfg; never start a domain."""
import argparse
import pathlib
import re
import shutil
import uuid


def prepare(image, destination, firmware, controller, cpus):
    image = pathlib.Path(image)
    if not image.is_file() or image.is_symlink() or image.stat().st_size < 512:
        raise ValueError("Select a regular, nonempty raw MINIX HDD image")
    with image.open("rb") as stream:
        mbr = stream.read(512)
    if mbr[510:] != b"\x55\xaa" or not any(mbr[n+4] == 0x81
                                          for n in range(446, 510, 16)):
        raise ValueError("Expected a raw MINIX HDD image with an MBR MINIX partition")
    if firmware not in ("seabios", "ovmf") or controller not in ("ide", "ahci"):
        raise ValueError("Unsupported HVM firmware/controller combination")
    if cpus not in (1, 2, 4, 8):
        raise ValueError("Expected 1, 2, 4 or 8 vCPUs")
    destination = pathlib.Path(destination)
    if destination.exists() or destination.is_symlink():
        raise FileExistsError("Refusing to overwrite an existing test directory")
    # Resolve the parent, but do not follow a potentially racing leaf.
    destination = destination.parent.resolve(strict=True) / destination.name
    if not re.fullmatch(r"/[A-Za-z0-9_./-]+", str(destination)):
        raise ValueError("Use a test directory path without xl.cfg metacharacters")
    destination.mkdir(mode=0o700)
    try:
        disk = destination / "disk.img"
        # Create an independent copy, not a hardlink or the original disk.
        shutil.copyfile(image, disk)
        disk.chmod(0o600)
        config = destination / "minix.cfg"
        domain = "minix-hvm-" + uuid.uuid4().hex[:12]
        text = f'''name = "{domain}"
type = "hvm"
device_model_version = "qemu-xen"
bios = "{firmware}"
hdtype = "{controller}"
memory = 2048
vcpus = {cpus}
boot = "c"
disk = [ 'format=raw,vdev=hda,access=rw,target={disk}' ]
vif = []
vnc = 1
vnclisten = "127.0.0.1"
vncunused = 1
serial = "pty"
on_poweroff = "destroy"
on_reboot = "destroy"
on_crash = "destroy"
'''
        with config.open("x") as stream:
            stream.write(text)
        config.chmod(0o600)
    except BaseException:
        shutil.rmtree(destination)
        raise
    return config, domain


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", help="verified raw MINIX HDD image")
    parser.add_argument("directory", help="new directory for the disposable copy")
    parser.add_argument("--firmware", choices=("seabios", "ovmf"), default="seabios")
    parser.add_argument("--controller", choices=("ide", "ahci"), default="ide")
    parser.add_argument("--cpus", type=int, choices=(1, 2, 4, 8), default=1)
    args = parser.parse_args()
    config, domain = prepare(args.image, args.directory, args.firmware, args.controller, args.cpus)
    print(f"Prepared {config} (domain {domain}); not started.")
    print("Inspect the config, then run xl create CONFIG on the Xen host.")
    print("Use a matching BIOS/UEFI image and the correct guest SATA mode; Xen PV is not qualified.")


if __name__ == "__main__":
    main()
