#!/usr/bin/env python3
"""Boot the actual HDD or installation ISO through x64 OVMF; never use QEMU -kernel."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import shlex
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time

from test_minix_accounts import AccountConversation, account_checks
from minix_qemu_poweroff import verify_poweroff
from minix_gpt_image import inspect_gpt_image
from minix_rs_crash_probe import rs_crash_probe
from qa_virtio_console import guest_plan as console_plan, read_reply as console_reply, RECEIPT as CONSOLE_RECEIPT
from qa_virtio_input import (guest_plan as keyboard_plan, read_node as keyboard_node,
                            verify_events as keyboard_events, qmp_key, RECEIPT as KEYBOARD_RECEIPT)
from qa_virtio_fs import guest_plan as fs_plan, qemu_options as fs_qemu_options, qualification as fs_qualification
from qa_virtio_gpu import (guest_plan as gpu_plan, capture_scanout as gpu_capture,
                           qualification as gpu_qualification, geometry as gpu_geometry,
                           PROFILES as GPU_PROFILES)
from qa_virtio_snd import guest_plan as snd_plan, qemu_options as snd_qemu_options, qualification as snd_qualification
from qa_virtio_mouse import (guest_plan as mouse_plan, read_node as mouse_node,
                            verify_events as mouse_events, qmp_mouse, RECEIPT as MOUSE_RECEIPT,
                            tablet_plan, tablet_node, tablet_events, qmp_tablet, TABLET_RECEIPT)

# MINIX console canonical input has a 256-entry queue, including the
# terminating newline.  Keep commands comfortably below MAX_CANON.
CONSOLE_COMMAND_MAX = 240


def runtime_probe_checks(probe, nonce, expected):
    marker = nonce + "-runtime"
    def finished(command):
        return (f'({command}); rc=$?; echo runtime-exit-$rc; '
                f'test "$rc" -eq 0 && echo {marker}', marker, expected)

    check = finished(probe)
    if len(check[0].encode("ascii")) <= CONSOLE_COMMAND_MAX:
        return [check]

    # Reassemble the exact script using separately acknowledged short lines.
    # printf %s (not echo) preserves quotes, backslashes and spaces.
    path = "/tmp/" + nonce + "-probe"
    ready = nonce + "-probe-ready"
    checks = [(f"umask 077; : > {path} && echo {ready}", ready, None)]
    offset = 0
    while offset < len(probe):
        label = nonce + "-probe-" + str(offset)
        end = min(offset + 100, len(probe))
        while True:
            command = (f"printf %s {shlex.quote(probe[offset:end])} >> {path}"
                       f" && echo {label}")
            if len(command.encode("ascii")) <= CONSOLE_COMMAND_MAX:
                break
            end -= 1
            if end == offset:
                raise ValueError("cannot frame runtime probe for MINIX console")
        checks.append((command, label, None))
        offset = end
    checks.append(finished("sh " + path))
    return checks


def shell_probe_command(script, argv=()):
    # The serial canonical input must never contain a physical newline in a
    # command. Escape backslashes before encoding newlines for POSIX printf.
    if not script.isascii() or "\x00" in script or "\r" in script:
        raise ValueError("shell probe must be ASCII with LF line endings")
    escaped = script.replace("\\", "\\\\").replace("\n", "\\n")
    return "printf '%b' " + shlex.quote(escaped) + " | sh -s --" + "".join(
        " " + shlex.quote(arg) for arg in argv)


parser = argparse.ArgumentParser(description=__doc__)
modes = parser.add_mutually_exclusive_group()
modes.add_argument("--cdrom", action="store_true")
modes.add_argument("--install-to", type=Path, metavar="DISPOSABLE_RAW_DISK")
modes.add_argument("--reinstall", action="store_true",
                   help="USB install, standalone boot, R/F reinstall and boot across SATA slots")
parser.add_argument("--check-home", help=argparse.SUPPRESS)
parser.add_argument("--gpt", action="store_true", help="use the native GPT install/reinstall profile")
parser.add_argument("--full-reinstall", action="store_true", help="erase home during --reinstall")
parser.add_argument("--upgrade-from", type=Path, help="first install a different USB image before --reinstall")
modes.add_argument("--installed", action="store_true")
modes.add_argument("--ahci-recovery", action="store_true",
                   help="controlled AHCI refresh on a private scratch disk, USB RAM root only")
parser.add_argument("--disk-slot", type=int, choices=range(6), default=0,
                    help="attach the target at this AHCI slot (IDE: 0 or 1)")
parser.add_argument("--cpus", type=int, choices=(1, 2, 4, 8), default=1,
                    help="require this many online CPUs in the guest")
parser.add_argument("--virtio", action="store_true",
                    help="boot prebuilt HDD over transitional VirtIO block (not installed ESP)")
parser.add_argument("--nvme-root", action="store_true",
                    help="experimental native NVMe root, no alternate boot disks")
parser.add_argument("--usb-root", action="store_true",
                    help="experimental native USB root, no SATA or RAM-root fallback")
parser.add_argument("--virtio-net", action="store_true", help="probe one restricted VirtIO NIC")
parser.add_argument("--virtio-net-functional", action="store_true",
                    help="also test DHCPv4 and IPv6 SLAAC on a disposable isolated VirtIO snapshot")
parser.add_argument("--virtio-rng", action="store_true",
                    help="start, exercise and restart the optional VirtIO entropy service")
parser.add_argument("--virtio-scsi", action="store_true",
                    help="perform real I/O on an isolated scratch VirtIO-SCSI disk")
parser.add_argument("--virtio-9p", action="store_true",
                    help="mount and read a private read-only VirtIO 9P export")
parser.add_argument("--virtio-fs", type=Path, metavar="PRIVATE_READONLY_SOCKET",
                    help="qualify one private, independently read-only VirtIO-FS export")
parser.add_argument("--virtio-console", action="store_true",
                    help="qualify the optional console and PTY over a private socket")
parser.add_argument("--virtio-input", action="store_true",
                    help="qualify optional modern VirtIO keyboard in a private guest")
parser.add_argument("--virtio-mouse", action="store_true",
                    help="qualify optional modern VirtIO relative mouse in a private guest")
parser.add_argument("--virtio-tablet", action="store_true",
                    help="qualify optional modern VirtIO absolute tablet in a private guest")
parser.add_argument("--virtio-snd", action="store_true",
                    help="qualify silent modern VirtIO PCM in a private guest")
parser.add_argument("--virtio-gpu", action="store_true",
                    help="qualify private modern VirtIO 2D scanout and exact pixels")
parser.add_argument("--virtio-gpu-resolution", choices=tuple(GPU_PROFILES),
                    help="exact private GPU scanout resolution (default 1024x768)")
parser.add_argument("--virtio-modern", action="store_true",
                    help="require modern-only VirtIO PCI for selected disk and/or NIC")
parser.add_argument("--poweroff", action="store_true",
                    help="require a guest-shutdown QMP event after checks")
parser.add_argument("--require-acpi-service", action="store_true",
                    help="require the experimental ACPI userspace service to initialize")
parser.add_argument("--keep-cd", type=Path, help="keep installer ISO behind the boot HDD")
parser.add_argument("--ahci", action="store_true",
                    help="attach the installed HDD through a SATA/AHCI controller")
parser.add_argument("--httpd-check", action="store_true",
                    help="test the installed bozohttpd over inherited files (no listener)")
parser.add_argument("--storage-only", action="store_true",
                    help="verify installed boot, mounts and basic I/O without userland regressions")
parser.add_argument("--runtime-memory", type=int, choices=(512, 1024, 2048), default=2048,
                    help="RAM in MiB for independent compiler diagnostics")
parser.add_argument("--runtime-check", choices=("elf", "kernel-symbols", "ldd-small", "ldd-cc", "rs-crash-recovery",
                    "cc-version", "compile-run", "static-compile", "cxx-compile", "parallel-vm", "service-refresh", "service-refresh-repeat", "isolation", "vm-smp", "vm-prefix", "vm-range", "vm-unmap-ownership"),
                    help="run one independent compiler diagnostic on an installed snapshot")
parser.add_argument("--usb-install", action="store_true",
                    help="install to a SATA target from a RAM-root USB image")
parser.add_argument("--reject", choices=("confirmation", "partitioned", "mounted"),
                    help="expect this installer refusal on a disposable --install-to disk")
for field in ("image", "code", "variables", "logdir"):
    parser.add_argument(field, type=Path)
args = parser.parse_args()
if args.virtio_net_functional and (not args.virtio_net or args.runtime_check or
        args.ahci_recovery or args.nvme_root or args.usb_root or args.storage_only or
        args.keep_cd or args.poweroff or args.httpd_check or args.disk_slot or args.gpt or
        args.installed or args.ahci or args.check_home or
        args.usb_install or args.reject):
    parser.error("--virtio-net-functional requires a standalone VirtIO network snapshot")
if args.virtio_modern and not (args.virtio or args.virtio_net or args.virtio_rng or
                               args.virtio_scsi or args.virtio_9p or args.virtio_fs or args.virtio_console or args.virtio_input or args.virtio_mouse or args.virtio_tablet or args.virtio_snd or args.virtio_gpu):
    parser.error("--virtio-modern requires a selected VirtIO device")
if args.virtio_fs and (not args.virtio or not args.virtio_modern or args.cdrom or
        args.install_to or args.reinstall or args.full_reinstall or args.upgrade_from or
        args.ahci_recovery or args.runtime_check or args.usb_root or args.nvme_root or
        args.storage_only or args.virtio_net or args.virtio_net_functional or args.virtio_rng or
        args.virtio_scsi or args.virtio_9p or args.virtio_console or args.virtio_input or
        args.virtio_mouse or args.virtio_tablet or args.installed or args.ahci or
        args.usb_install or args.keep_cd or args.poweroff or args.reject or args.check_home or
        args.gpt or args.disk_slot or args.httpd_check):
    parser.error("--virtio-fs requires a standalone modern VirtIO HDD snapshot and private read-only socket")
if args.virtio_snd and (not args.virtio or not args.virtio_modern or args.cdrom or
        args.install_to or args.reinstall or args.full_reinstall or args.upgrade_from or
        args.ahci_recovery or args.runtime_check or args.usb_root or args.nvme_root or
        args.storage_only or args.virtio_net or args.virtio_net_functional or args.virtio_rng or
        args.virtio_scsi or args.virtio_9p or args.virtio_console or args.virtio_input or
        args.virtio_mouse or args.virtio_tablet or args.virtio_fs or args.installed or args.ahci or
        args.usb_install or args.keep_cd or args.poweroff or args.reject or args.check_home or
        args.gpt or args.disk_slot or args.httpd_check):
    parser.error("--virtio-snd requires a standalone modern VirtIO HDD snapshot and private silent PCM only")
if args.virtio_gpu_resolution and not args.virtio_gpu:
    parser.error("--virtio-gpu-resolution requires --virtio-gpu")
gpu_profile = args.virtio_gpu_resolution or "1024x768"
gpu_width, gpu_height = gpu_geometry(gpu_profile)
if args.virtio_gpu and (not args.virtio or not args.virtio_modern or args.cdrom or
        args.install_to or args.reinstall or args.full_reinstall or args.upgrade_from or
        args.ahci_recovery or args.runtime_check or args.usb_root or args.nvme_root or
        args.storage_only or args.virtio_net or args.virtio_net_functional or args.virtio_rng or
        args.virtio_scsi or args.virtio_9p or args.virtio_console or args.virtio_input or
        args.virtio_mouse or args.virtio_tablet or args.virtio_fs or args.virtio_snd or args.installed or args.ahci or
        args.usb_install or args.keep_cd or args.poweroff or args.reject or args.check_home or
        args.gpt or args.disk_slot or args.httpd_check or args.require_acpi_service):
    parser.error("--virtio-gpu requires a standalone modern VirtIO HDD snapshot and private GPU only")
snd_options = []
if args.virtio_snd:
    try:
        version = subprocess.check_output(["qemu-system-x86_64", "--version"], text=True, timeout=5)
        snd_options = snd_qemu_options(version)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        parser.error(str(error))
fs_options = []
if args.virtio_fs:
    try:
        fs_options = fs_qemu_options(args.virtio_fs)
    except (OSError, ValueError) as error:
        parser.error(str(error))
if args.virtio_console and (not args.virtio or args.cdrom or args.install_to or
        args.reinstall or args.full_reinstall or args.upgrade_from or args.ahci_recovery or
        args.runtime_check or args.usb_root or args.nvme_root or args.storage_only or
        args.virtio_net or args.virtio_net_functional or args.virtio_rng or args.virtio_scsi or
        args.virtio_9p or args.virtio_input or args.virtio_mouse or args.virtio_tablet or args.installed or args.ahci or args.usb_install or args.keep_cd or
        args.poweroff or args.reject or args.check_home or args.gpt or args.disk_slot or args.httpd_check):
    parser.error("--virtio-console requires a standalone VirtIO HDD snapshot and private console only")
if (args.virtio_input or args.virtio_mouse or args.virtio_tablet) and (not args.virtio or not args.virtio_modern or
        sum((args.virtio_input, args.virtio_mouse, args.virtio_tablet)) != 1 or args.cdrom or args.install_to or
        args.reinstall or args.full_reinstall or args.upgrade_from or args.ahci_recovery or
        args.runtime_check or args.usb_root or args.nvme_root or args.storage_only or
        args.virtio_net or args.virtio_net_functional or args.virtio_rng or args.virtio_scsi or
        args.virtio_9p or args.virtio_console or args.installed or args.ahci or args.usb_install or args.keep_cd or
        args.poweroff or args.reject or args.check_home or args.gpt or args.disk_slot or args.httpd_check):
    parser.error("--virtio-input/--virtio-mouse/--virtio-tablet requires a standalone modern VirtIO HDD snapshot and one private input device only")
if (args.virtio_rng or args.virtio_scsi or args.virtio_9p) and (args.cdrom or args.install_to or args.reinstall or args.ahci_recovery or
                        args.runtime_check or args.usb_root or args.nvme_root or args.storage_only):
    parser.error("optional VirtIO service checks require an installed-system HDD snapshot")
virtio_mode = "disable-legacy=on,disable-modern=off" if args.virtio_modern else "disable-modern=on"
image, code, variables, logdir = args.image, args.code, args.variables, args.logdir
if args.ahci_recovery:
    from qa_ahci_refresh import (guest_script, prepare_scratch, validate_inputs,
                                 validate_qemu_path, verify_scratch)
    if (args.full_reinstall or args.upgrade_from or args.check_home or args.gpt or
            args.usb_install or args.usb_root or args.nvme_root or args.virtio or
            args.virtio_net or args.ahci or args.storage_only or args.keep_cd or
            args.disk_slot or args.runtime_check or args.reject or args.poweroff):
        parser.error("--ahci-recovery uses only the USB RAM installer and an internal scratch disk")
    try:
        validate_inputs(image, code, variables)
        validate_qemu_path(logdir)
    except (ValueError, OSError) as exc:
        parser.error(str(exc))

if (args.full_reinstall or args.upgrade_from) and not args.reinstall:
    parser.error("--full-reinstall and --upgrade-from require --reinstall")
if args.usb_root and args.nvme_root:
    parser.error("select only one experimental root transport")
if (args.usb_root or args.nvme_root) and (args.virtio or args.ahci or args.installed or args.cdrom or args.install_to or args.reinstall or args.runtime_check or args.disk_slot or args.keep_cd or args.usb_install):
    parser.error("experimental roots require a prebuilt HDD image and no alternate disks")
if args.virtio and (args.cdrom or args.install_to or args.reinstall or args.installed or args.ahci):
    parser.error("--virtio currently tests the prebuilt HDD only")
if (args.poweroff or args.virtio_net) and (args.cdrom or args.install_to or args.reinstall):
    parser.error("--poweroff and --virtio-net require a standalone HDD snapshot")
if args.reinstall and (args.cpus != 1 or args.require_acpi_service):
    parser.error("--reinstall has its own boot matrix; run these probes separately")
if args.gpt and (not (args.install_to or args.reinstall or args.installed) or
                 args.reject or args.runtime_check):
    parser.error("--gpt requires install/reinstall/installed without rejection or runtime probes")
if args.check_home and (not args.installed or not re.fullmatch("absent|uefi[0-9a-f]{8}", args.check_home)):
    parser.error("invalid home marker")


def boot_disk(name, index, marker=None):
    run_guest(name, "--installed", "--storage-only", "--ahci", "--disk-slot", str(index),
              *(["--check-home", marker] if marker else []), str(target))


def run_guest(name, *options):
    nvram = Path(work.name) / (name + ".fd")
    shutil.copyfile(template, nvram)
    subprocess.run([sys.executable, __file__, *(["--gpt"] if args.gpt else []),
                    *options, str(code), str(nvram),
                    str(logdir / name)], check=True)


def efi_identity(path):
    if args.gpt:
        info = inspect_gpt_image(path)
        return info.metadata_hash, info.esp_hash
    with path.open("rb") as stream:
        mbr = stream.read(512)
        offset, sectors = struct.unpack_from("<II", mbr, 470)
        if sectors != 131072 or not offset:
            raise RuntimeError("unexpected ESP layout")
        stream.seek(offset * 512)
        return mbr[440:], hashlib.sha256(stream.read(sectors * 512)).digest()


if args.reinstall:
    if any((args.usb_install, args.reject, args.runtime_check,
            args.keep_cd, args.ahci, args.storage_only)):
        parser.error("--reinstall manages its own disposable drives")
    work = tempfile.TemporaryDirectory()
    target = Path(work.name) / "sata.img"
    with target.open("xb") as disk:
        disk.truncate(4 * 1024**3)
    template = variables
    variables = Path(work.name) / "reinstall.fd"
    shutil.copyfile(template, variables)
    run_guest("first", "--usb-install", "--install-to", str(target),
              "--disk-slot", str(args.disk_slot), str(args.upgrade_from or image))
    boot_disk("before", args.disk_slot)
    identity = efi_identity(target)
    args.install_to = target
    args.usb_install = True

cd_boot = args.cdrom or args.install_to is not None
install = args.install_to is not None
reject = args.reject
slot = args.disk_slot
if slot > 1 and (not (args.ahci or args.usb_install) or args.reject):
    parser.error("slots 2..5 require AHCI or USB/SATA install without refusal mode")
device = f"/dev/c0d{slot}"
partitions = [f"{device}p{i+1}" if args.gpt else f"{device}p0s{i}" for i in range(3)]
root_device, home_device, usr_device = partitions
esp_device = f"{device}p{0 if args.gpt else 1}"
setup_install = f"setup -{'G' if args.gpt else 'E'} {device}"
if slot and (not (install or args.installed) or args.runtime_check):
    parser.error("--disk-slot 1 requires installation or a non-runtime installed probe")
if args.keep_cd and (not args.installed or args.ahci or not args.keep_cd.is_file()):
    parser.error("--keep-cd requires an installed IDE disk and an ISO")
if args.usb_install and (not install or reject):
    parser.error("--usb-install requires --install-to without --reject")
if args.storage_only and not (args.installed or args.usb_root or args.nvme_root):
    parser.error("--storage-only requires installed or native USB/NVMe root")
if args.httpd_check and (not (args.installed and args.ahci) or args.storage_only or args.runtime_check):
    parser.error("--httpd-check requires full --installed --ahci checks")
if args.runtime_check and not (args.installed and args.ahci):
    parser.error("--runtime-check requires --installed --ahci")
if args.ahci and not args.installed:
    parser.error("--ahci requires --installed")
if reject and not install:
    parser.error("--reject requires --install-to")


def disk_sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as disk:
        for chunk in iter(lambda: disk.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


if install:
    target = args.install_to
    # CI creates the target; never take a host block device.
    if not target.is_file() or target.is_symlink() or target.stat().st_size != 4 * 1024**3:
        parser.error("--install-to must be a disposable regular 4 GiB raw file")
    with target.open("rb") as disk:
        blank = not any(disk.read(65536))
        disk.seek(-65536, 2)
        blank = blank and not any(disk.read(65536))
    if reject in ("partitioned", "mounted"):
        if blank:
            parser.error(f"--reject {reject} needs a disk with existing partitions")
    elif not blank and not args.reinstall:
        parser.error("--install-to already has disk metadata")
if args.installed and args.gpt:
    try:
        gpt = inspect_gpt_image(image)
    except (RuntimeError, OSError) as exc:
        parser.error(str(exc))
    root_handoff = f"MINIX boot: GPT ESP {gpt.esp_guid} selected {root_device}"
elif args.installed:
    with image.open("rb") as disk:
        mbr = disk.read(512)
        if len(mbr) != 512 or mbr[510:] != b"\x55\xaa":
            parser.error("installed HDD has no valid MBR")
        signature = mbr[440:444].hex()
        # Runtime-only diagnostics can also inspect pre-signature artifacts.
        if signature == "00000000" and not args.runtime_check:
            parser.error("missing installed MBR signature")
        first, esp = struct.unpack_from("<B3xB3xII", mbr, 446), struct.unpack_from(
            "<B3xB3xII", mbr, 462)
        if (first[:3] != (0x80, 0x81, 2048) or esp[:2] != (0, 0xEF) or
                first[3] <= 0 or first[2] + first[3] != esp[2] or esp[3] != 131072 or
                (esp[2] + esp[3]) * 512 > image.stat().st_size or any(mbr[478:510])):
            parser.error("installed HDD does not contain the expected MINIX + EFI layout")
        disk.seek(esp[2] * 512)
        boot_sector = disk.read(512)
        if boot_sector[510:] != b"\x55\xaa" or boot_sector[82:90] != b"FAT32   ":
            parser.error("installed EFI partition has no FAT32 boot sector")
    root_handoff = f"MINIX boot: MBR {signature} selected {root_device}"
logdir.mkdir(parents=True, exist_ok=True)
sockpath = logdir / "uefi-serial.sock"
sockpath.unlink(missing_ok=True)
qmppath = logdir / "uefi-qmp.sock"
qmppath.unlink(missing_ok=True)
nonce = "uefi" + secrets.token_hex(4)
# Never attach the boot image as a SCSI test target or expose repository data.
# The daemon/export and scratch disk are created solely for this invocation.
device_fixture = tempfile.TemporaryDirectory(prefix="minix-virtio-devices-") if (
    args.virtio_scsi or args.virtio_9p or args.virtio_console) else None
scsi_scratch = p9_export = None
vc_socket = Path(device_fixture.name) / "console.sock" if args.virtio_console else None
vc_channel = None
vc_ready, vc_replies = {}, {}
vk_inject, vk_captures, vk_nodes, vk_selected = {}, {}, {}, {}
vm_inject, vm_captures, vm_nodes, vm_selected = {}, {}, {}, {}
if args.virtio_scsi:
    scsi_scratch = Path(device_fixture.name) / "scsi.raw"
    with scsi_scratch.open("xb") as disk:
        disk.truncate(32 * 1024 * 1024)
if args.virtio_9p:
    p9_export = Path(device_fixture.name) / "export"
    p9_export.mkdir(mode=0o700)
    (p9_export / "test-file").write_text(nonce + "-p9\n")
    (p9_export / "link").symlink_to("test-file")
checks = [
    (f"echo {nonce}-$(id -u)", nonce + "-0", None),
    (f"uname -a && echo {nonce}-u", nonce + "-u", r"(?im)^minix[ \t]+"),
    (f"pwd && echo {nonce}-p", nonce + "-p", r"(?m)^/[^ \t\r\n]*$"),
    (f"test -r /etc/passwd && echo {nonce}-r", nonce + "-r", None),
    # Exercise process creation, wait status and a real pipe through userland.
    (f'(exit 7) & p=$!; wait "$p"; test "$?" -eq 7 && echo {nonce}-w',
     nonce + "-w", None),
    (f'test "$(printf abc | tr a-z A-Z)" = ABC && echo {nonce}-i',
     nonce + "-i", None),
    # Use a unique directory on the snapshot-backed guest filesystem.
    # Require successful write, rename, read-back and cleanup.
    (f'd=/tmp/{nonce}; (umask 077; mkdir "$d" && cd "$d" && '
     f'printf %s {nonce} > a && mv a b && test "$(cat b)" = {nonce} && '
     f'rm b && cd / && rmdir "$d") && echo {nonce}-f',
     nonce + "-f", None),
]
storage_checks = checks.copy()
checks.extend([
    # Test fork/wait and signal delivery separately. Both must pass.
    (f'd=/tmp/{nonce}-p1a; (umask 077; mkdir "$d" && cd "$d" && '
     f'/usr/tests/minix-posix/test1 1 && cd / && rmdir "$d") && echo {nonce}-t1-fork',
     nonce + "-t1-fork", r"(?m)^Test +1 +ok[ \t]*$"),
    (f'd=/tmp/{nonce}-p1b; (umask 077; mkdir "$d" && cd "$d" && '
     f'/usr/tests/minix-posix/test1 2 && cd / && rmdir "$d") && echo {nonce}-t1-signal',
     nonce + "-t1-signal", r"(?m)^Test +1 +ok[ \t]*$"),
    (f'd=/tmp/{nonce}-p2; (umask 077; mkdir "$d" && cd "$d" && '
     f'/usr/tests/minix-posix/test2 && cd / && rmdir "$d") && echo {nonce}-t2',
     nonce + "-t2", r"(?m)^Test +2 +ok[ \t]*$"),
    (f'd=/tmp/{nonce}-dl; (umask 077; mkdir "$d" && cd "$d" && '
     f'/usr/tests/minix-posix/test63 /usr/tests/minix-posix/mod && '
     f'cd / && rmdir "$d") && echo {nonce}-dl',
     nonce + "-dl", r"(?m)^Test +63 +ok[ \t]*$"),
])

# M05: test both database versions under an alternate root. The live
# /etc databases cannot supply the version for both fixtures.
for version in (0, 1):
    root = f"/tmp/{nonce}-pw{version}"
    marker = f"{nonce}-pw{version}"
    record = "m05:*:1234:1234::0:0:M05:/tmp:/bin/sh"
    updated = "m05:*:1235:1234::0:0:M05:/tmp:/bin/sh"
    checks.extend([
        (f'd={root}; (umask 077; mkdir "$d" && mkdir "$d/etc" && '
         f"printf '%s\\n' '{record}' > \"$d/etc/ptmp\" && "
         f'/usr/sbin/pwd_mkdb -V {version} -p -d "$d" "$d/etc/ptmp") && echo {marker}-create',
         marker + "-create", None),
        (f'd={root}; cp "$d/etc/master.passwd" "$d/etc/ptmp" && '
         f'/usr/sbin/pwd_mkdb -p -d "$d" "$d/etc/ptmp" && echo {marker}-rebuild',
         marker + "-rebuild", None),
        (f'd={root}; (umask 077; '
         f"printf '%s\\n' '{updated}' > \"$d/etc/ptmp\" && "
         f'/usr/sbin/pwd_mkdb -u m05 -V {version} -p -d "$d" "$d/etc/ptmp") '
         f'&& echo {marker}-update', marker + "-update", None),
        (f'd={root}; test -s "$d/etc/pwd.db" && test -s "$d/etc/spwd.db" && '
         f'grep "^m05:[*]:1235:1234:" "$d/etc/passwd" && '
         f'test ! -e "$d/etc/pwd.db.tmp" && test ! -e "$d/etc/spwd.db.tmp" && '
         f'rm -r "$d" && echo {marker}-verify', marker + "-verify", None),
    ])

# Rebuild the guest's real databases on its disposable QEMU snapshot.
# Preserve all account entries and check libc lookup after regeneration.
checks.append((
    f'(umask 077; p=/etc/{nonce}-ptmp; cp /etc/master.passwd "$p" && '
    f'/usr/sbin/pwd_mkdb -p "$p" && test "$(id -u root)" = 0) && echo {nonce}-pw-live',
    nonce + "-pw-live", None))

checks.extend(account_checks(nonce))

if args.httpd_check:
    # Transfer the very same shell body exercised by the host smoke,
    # using the existing acknowledged console-safe script framing.
    httpd_probe = (Path(__file__).parent / "test_bozohttpd_http.sh").read_text(encoding="ascii")
    checks.extend(runtime_probe_checks(shell_probe_command(httpd_probe), nonce,
                                       r"(?m)^MINIX_BOZOHTTPD_HTTP_OK[ \t]*$"))

if args.storage_only:
    checks = storage_checks

if args.ahci_recovery:
    recovery_directory, recovery_disk = prepare_scratch(nonce)
    checks = storage_checks[:4] + runtime_probe_checks(
        guest_script(nonce), nonce, r"(?m)^M12C_RS_REFRESH_COMPLETED\s*$[\s\S]*^M12C_AHCI_DATA_VERIFIED\s*$")
    medium_args = [
        "-device", "qemu-xhci,id=usb",
        "-drive", f"file={image},format=raw,if=none,id=stick,readonly=on",
        "-device", "usb-storage,bus=usb.0,drive=stick,bootindex=1",
        "-device", "ich9-ahci,id=sata",
        # Only this newly created regular file can receive guest disk writes.
        "-drive", f"file={recovery_disk},format=raw,if=none,id=target,cache=writethrough",
        "-device", "ide-hd,bus=sata.0,drive=target",
    ]
elif cd_boot:
    # The installation CD is read-only and has no preinstalled disk.
    checks = checks[:4] + [
        (f"test -r /i386/binary/sets/minix-base.tgz && echo {nonce}-cd", nonce + "-cd", None),
        (f"command -v setup && echo {nonce}-setup", nonce + "-setup", None),
        (f"test -r /i386/binary/uefi-esp.img && test -s /i386/binary/uefi-esp.img && echo {nonce}-esp",
         nonce + "-esp", None),
    ]
    if args.usb_install:
        checks.extend([
            (f'test "$(sysenv bootramdisk)" = 1 && echo {nonce}-ramroot', nonce + "-ramroot", None),
            (f'test "$(sysenv ahci)" = yes && echo {nonce}-installer-ahci',
             nonce + "-installer-ahci", None),
            (f"test ! -e /CD && echo {nonce}-no-cd", nonce + "-no-cd", None),
            (f"test -d /mnt && echo {nonce}-mountpoint", nonce + "-mountpoint", None),
            (f"grep -q ' on / type ' /proc/mounts && echo {nonce}-live-mount-table",
             nonce + "-live-mount-table", None),
        ])
        medium_args = [
            "-device", "qemu-xhci,id=usb",
            "-drive", f"file={image},format=raw,if=none,id=stick,readonly=on",
            "-device", "usb-storage,bus=usb.0,drive=stick,bootindex=1",
            "-device", "ich9-ahci,id=sata",
            "-drive", f"file={target},format=raw,if=none,id=target",
            "-device", f"ide-hd,bus=sata.{slot},drive=target",
        ]
    else:
        medium_args = ["-cdrom", str(image), "-boot", "d"]
    if install and not args.usb_install:
        # No snapshot or read-only flag: unintended writes must reach the image.
        writable = ",cache=writethrough" if reject else ""
        medium_args += ["-drive", f"file={target},format=raw,if=ide,index={slot}{writable}"]
    if reject == "mounted":
        mountpoint = f"/tmp/{nonce}-mounted"
        checks.append((
            f'mkdir {mountpoint} && mount -r {usr_device} {mountpoint} && '
            f"grep '^{usr_device}[[:space:]]' /etc/mtab && echo {nonce}-mounted",
            nonce + "-mounted", None))
    elif reject == "partitioned":
        checks.append((
            f"test -b {device}p0 && devsize {device}p0 >/dev/null && "
            f"! grep -q '^{device}' /etc/mtab && " + f"echo {nonce}-unmounted",
            nonce + "-unmounted", None))
elif args.runtime_check:
    medium_args = [
        "-drive", f"file={image},format=raw,if=none,id=minix-sata,snapshot=on",
        "-device", "ide-hd,bus=ide.0,drive=minix-sata,bootindex=1",
    ]
elif args.ahci:
    medium_args = [
        "-device", "ich9-ahci,id=sata",
        "-drive", f"file={image},format=raw,if=none,id=minix-sata,snapshot=on",
        "-device", f"ide-hd,bus=sata.{slot},drive=minix-sata,bootindex=1",
    ]
elif args.nvme_root:
    if any(not p.is_file() or p.is_symlink() or not p.stat().st_size or "," in str(p)
           for p in (image, code, variables)):
        parser.error("NVMe probe requires nonempty regular image and firmware files")
    medium_args = [
        "-drive", f"file={image},format=raw,if=none,id=nvme-disk,snapshot=on",
        "-device", "nvme,drive=nvme-disk,serial=MINIXNVME001,bootindex=1",
    ]
elif args.usb_root:
    if any(not p.is_file() or p.is_symlink() or not p.stat().st_size or "," in str(p)
           for p in (image, code, variables)):
        parser.error("USB probe requires nonempty regular image and firmware files")
    medium_args = [
        "-device", "qemu-xhci,id=usb",
        "-drive", f"file={image},format=raw,if=none,id=stick,snapshot=on",
        "-device", "usb-storage,bus=usb.0,drive=stick,bootindex=1",
    ]
elif args.virtio:
    medium_args = [
        "-drive", f"file={image},format=raw,if=none,id=virtio-disk,snapshot=on",
        "-device", f"virtio-blk-pci,{virtio_mode},drive=virtio-disk,bootindex=1",
    ]
elif args.installed:
    medium_args = [
        "-drive", f"file={image},format=raw,if=none,id=osdisk,snapshot=on",
        "-device", f"ide-hd,bus=ide.0,unit={slot},drive=osdisk,bootindex=1",
    ]
    if args.keep_cd:
        medium_args += [
            "-drive", f"file={args.keep_cd},format=raw,if=none,id=installer,readonly=on",
            "-device", "ide-cd,bus=ide.1,drive=installer,bootindex=2",
        ]
else:
    medium_args = ["-drive", f"file={image},format=raw,if=ide,snapshot=on"]

spare = None
if slot:
    # A disposable first disk prevents treating a lone IDE slave as master.
    # Do NOT use snapshot=on for this disk: writes must reach the raw file so
    # the test can detect accidental changes to an unrelated disk.
    spare = logdir / "spare.img"
    with spare.open("xb") as stream:
        stream.truncate(16 * 1024**2)
        stream.seek(1024 * 1024)
        stream.write(b"MINIX neighboring disk canary\n")
    spare_before = disk_sha256(spare)
    medium_args += [
        "-drive", f"file={spare},format=raw,if=none,id=spare,cache=writethrough",
        "-device", ("ide-hd,bus=sata.0" if args.ahci or args.usb_install else
                    "ide-hd,bus=ide.0,unit=0") + ",drive=spare",
    ]

if args.installed:
    checks = checks[:4] + [
        (f"mount | grep '^{root_device} on / ' && echo {nonce}-rootdisk",
         nonce + "-rootdisk", None),
        (f"mount | grep '^{usr_device} on /usr ' && echo {nonce}-usrdisk",
         nonce + "-usrdisk", None),
        (f"mount | grep '^{home_device} on /home ' && echo {nonce}-homedisk",
         nonce + "-homedisk", None),
        (f"test ! -e /CD && echo {nonce}-not-cd", nonce + "-not-cd", None),
    ] + checks[4:]
    if args.ahci:
        checks.insert(4, (f'test "$(sysenv ahci)" = yes && echo {nonce}-ahci',
                          nonce + "-ahci", None))


if args.reinstall:
    # Seed markers offline. Installed probes use snapshots by design.
    for part, partition in enumerate(partitions):
        checks.append((f"mount {partition} /mnt && echo {nonce} > /mnt/reinstall-id "
                       f"&& umount {partition} && echo {nonce}-seed{part}",
                       f"{nonce}-seed{part}", None))
if args.check_home:
    home_check = ("test ! -e /home/reinstall-id" if args.check_home == "absent" else
                  f'test "$(cat /home/reinstall-id)" = {args.check_home}')
    checks.extend([
        (f"{home_check} && "
         f'test ! -e /reinstall-id && test ! -e /usr/reinstall-id && echo {nonce}-markers',
         nonce + "-markers", None),
        (f'test -s /usr/adm/minix-efi-previous.img && echo {nonce}-esp-backup',
         nonce + "-esp-backup", None),
        (f'setup </dev/null; test $? -eq 1 && echo {nonce}-no-source',
         nonce + "-no-source", "Setup aborted before disk selection"),
    ])

if args.runtime_check:
    # Each invocation uses a fresh snapshot and executes only one risky probe.
    probes = {
        "elf": "ls -l /usr/bin/cc /usr/bin/clang*; file /usr/bin/cc; "
               "readelf -h /usr/bin/cc && readelf -l /usr/bin/cc && readelf -d /usr/bin/cc",
        "kernel-symbols": "k=/boot/minix_latest/kernel; ls -l \"$k\" && file \"$k\" && "
                          "nm -n \"$k\" | awk '$1 ~ /^[0-9a-fA-F]+$/ && "
                          "\"x\" $1 >= \"xf041e000\" && \"x\" $1 <= \"xf0422000\" {print}'",
        "ldd-small": "ldd /bin/ls",
        "ldd-cc": "ldd /usr/bin/cc",
        "cc-version": "cc --version",
        "vm-smp": "/usr/tests/minix-posix/test74 --smp-stress",
        "vm-prefix": "/usr/tests/minix-posix/test74 --prefix-unmap",
        "vm-range": "/usr/tests/minix-posix/test74 --invalid-range",
        "vm-unmap-ownership": "/usr/tests/minix-posix/test74 --unmap-ownership",
        "compile-run": "d=/tmp/" + nonce + "; mkdir \"$d\" && cd \"$d\" && "
                       "printf '%s\\n' '#include <stdio.h>' "
                       "'int main(void){puts(\"MINIX_CC_OK\");return 0;}' > main.c && "
                       "cc main.c -o main && ./main",
        "isolation": "(kill -SEGV $$) & p=$!; wait \"$p\"; test \"$?\" -ne 0",
    }
    probes["rs-crash-recovery"] = rs_crash_probe(nonce)
    probes["static-compile"] = (
        f'd=/tmp/{nonce}; mkdir "$d" && cd "$d" && '
        "printf '%s\\n' 'int main(void){return 0;}' > main.c && "
        "cc -static main.c -o main && ./main")
    probes["cxx-compile"] = (
        f'd=/tmp/{nonce}; mkdir "$d" && cd "$d" && '
        "printf '%s\\n' '#include <iostream>' 'int main(){std::cout << 42;}' > main.cc && "
        'c++ main.cc -o main && test "$(./main)" = 42')
    probes["parallel-vm"] = (
        f'd=/tmp/{nonce}; mkdir "$d" && cd "$d" && '
        'pids=""; for n in 1 2 3 4; do '
        '(mkdir "$n" && cd "$n" && /usr/tests/minix-posix/test74 --prefix-unmap) & '
        'pids="$pids $!"; done; rc=0; for p in $pids; do wait "$p" || rc=1; done; '
        'test "$rc" = 0')
    # Only a non-core driver, on a disposable snapshot. RS refresh
    # terminates/restarts this service; ensure the device works afterwards.
    # A restarted random driver returns EAGAIN until it has enough entropy.
    # Do not retry a failed refresh, a short read or any other device error.
    probes["service-refresh"] = (
        'read32() { tries=$1; while :; do '
        'if msg=$(LC_ALL=C dd if=/dev/urandom of=/dev/null bs=32 count=1 2>&1); '
        'then echo "$msg"; echo "$msg" | grep -qx "1+0 records out"; return $?; fi; '
        'echo "$msg"; case "$msg" in *"Resource temporarily unavailable"*) '
        'test "$tries" -gt 0 || return 1; tries=$((tries-1)); sleep 1 || return 1;; '
        '*) return 1;; esac; done; }; '
        'read32 0 && minix-service refresh random && read32 240')
    # Exercise a second restart on the same live guest, after successful
    # reseeding. A failure from either cycle stops the probe immediately.
    probes["service-refresh-repeat"] = (probes["service-refresh"] +
        ' && minix-service refresh random && read32 240')
    # The isolation probe must signal its own child, not the parent shell.
    probes["isolation"] = "sh -c 'kill -SEGV $$; exit 0' & p=$!; wait \"$p\"; test \"$?\" -gt 128"
    probe = probes[args.runtime_check]
    expected = {
        "compile-run": r"(?m)^MINIX_CC_OK[ \t]*$",
        "rs-crash-recovery": r"(?m)^MINIX_RS_CRASH_RECOVERY_OK[ \t]*$",
        "vm-smp": r"(?m)^MINIX_VM_SMP_OK[ \t]*$",
        "vm-prefix": r"(?m)^MINIX_VM_PREFIX_OK[ \t]*$",
        "vm-range": r"(?m)^MINIX_VM_RANGE_OK[ \t]*$",
        "vm-unmap-ownership": r"(?m)^MINIX_VM_UNMAP_OWNERSHIP_OK[ \t]*$",
        "cc-version": r"(?im)^.*clang version ",
        "ldd-cc": r"(?m)^.*libc\.so\.12",
    }.get(args.runtime_check)
    checks = [
        (f"echo {nonce}-$(id -u)", nonce + "-0", None),
        (f"uname -a && echo {nonce}-u", nonce + "-u", r"(?im)^minix[ \t]+"),
        (f"mount | grep '^{root_device} on / ' && echo {nonce}-rootdisk", nonce + "-rootdisk", None),
        (f"mount | grep '^{usr_device} on /usr ' && echo {nonce}-usrdisk", nonce + "-usrdisk", None),
        *runtime_probe_checks(probe, nonce, expected),
        (f"echo {nonce}-alive-$(id -u)", nonce + "-alive-0", None),
    ]

if args.usb_root or args.nvme_root:
    checks.insert(0, (
        f"mount | grep '^/dev/.* on / ' && "
        f"test \"$(sysenv bootramdisk 2>/dev/null)\" != 1 && echo {nonce}-native-root",
        nonce + "-native-root", None))
if args.nvme_root:
    from minix_nvme_probe import guest_probe, nvme_block_counters, require_io
    checks.extend(runtime_probe_checks(guest_probe(nonce), nonce, None))
if args.virtio_net:
    checks.append((
        'set -- $(ifconfig -l | tr " " "\\n" | grep -v "^lo[0-9]"); '
        'test "$#" = 1 && ifconfig "$1" inet 10.0.2.15 netmask 255.255.255.0 up && '
        f'ping -v -n -c 1 10.0.2.2 && echo {nonce}-virtio-net',
        nonce + "-virtio-net", None))
if args.virtio_net_functional:
    network_probe = (Path(__file__).parent / "qa_virtio_network.sh").read_text()
    checks.extend(runtime_probe_checks(shell_probe_command(network_probe, (nonce,)), nonce,
                  r"(?m)^MINIX_VIRTIO_NETWORK_FUNCTIONAL_OK[ \t]*$"))
if args.virtio_rng:
    for attempt in (1, 2):
        checks.append((
            "minix-service up /service/virtio_rng -label virtio_rng && sleep 3 && "
            'test "$(dd if=/dev/urandom bs=32 count=1 2>/dev/null | wc -c)" -eq 32 && '
            "minix-service down virtio_rng && "
            f"echo {nonce}-rng-{attempt}",
            nonce + f"-rng-{attempt}", None))
if args.virtio_scsi:
    for label, command in (
        ("scsi-start", "rm -f /dev/vscsi0 && mknod /dev/vscsi0 b 136 0 && "
         "minix-service up /service/virtio_scsi -dev /dev/vscsi0"),
        ("scsi-marker", f"printf %s {nonce}-scsi >/tmp/viotest-marker && "
         "dd if=/tmp/viotest-marker of=/tmp/viotest-sector bs=512 count=1 conv=sync"),
        ("scsi-write", "dd if=/tmp/viotest-sector of=/dev/vscsi0 bs=512 count=1"),
        ("scsi-read", "dd if=/dev/vscsi0 of=/tmp/viotest-read bs=512 count=1 && "
         "cmp /tmp/viotest-sector /tmp/viotest-read"),
        ("scsi-stop", "minix-service down virtio_scsi"),
    ):
        marker = nonce + "-" + label
        checks.append((command + " && echo " + marker, marker, None))
if args.virtio_9p:
    for attempt in (1, 2):
        for label, command in (
            ("mount", "mkdir -p /mnt/p9 && mount -r -t virtio_9p none /mnt/p9"),
            ("metadata", "test -f /mnt/p9/test-file && ls /mnt/p9 | grep '^test-file$'"),
            ("read", f'test "$(cat /mnt/p9/test-file)" = {nonce}-p9'),
            ("deny-write", "! (echo forbidden >/mnt/p9/new-file)"),
            ("deny-link", "! cat /mnt/p9/link"),
            ("unmount", "umount /mnt/p9"),
        ):
            marker = nonce + f"-p9-{attempt}-{label}"
            checks.append((f"({command}) && echo {marker}", marker, None))
if args.virtio_fs:
    checks.extend(fs_plan(nonce))
gpu_captures = {}
if args.virtio_gpu:
    gpu_checks, gpu_captures = gpu_plan(nonce)
    checks.extend(gpu_checks)
if args.virtio_snd:
    checks.extend(snd_plan(nonce))
if args.virtio_console:
    vc_checks, vc_ready, vc_replies = console_plan(nonce)
    checks.extend(vc_checks)
if args.virtio_input:
    vk_checks, vk_inject, vk_captures, vk_nodes = keyboard_plan(nonce)
    checks.extend(vk_checks)
if args.virtio_mouse or args.virtio_tablet:
    pointer_plan = tablet_plan if args.virtio_tablet else mouse_plan
    vm_checks, vm_inject, vm_captures, vm_nodes = pointer_plan(nonce)
    checks.extend(vm_checks)
if args.cpus > 1 or args.runtime_check == "vm-smp":
    checks.insert(0, (f'n=$(sysctl -n hw.ncpuonline) && echo online="$n" expected={args.cpus} && '
                      f'test "$n" = {args.cpus} && echo {nonce}-smp',
                      nonce + "-smp", None))

if args.usb_root:
    from minix_native_usb import native_usb_checks
    checks = native_usb_checks(nonce) + checks

if os.environ.get("MINIX_REQUIRE_RTC") == "1":
    host_now = int(time.time())
    checks.insert(0, (f't=$(date -u +%s) && test "$t" -ge {host_now - 120} && '
                      f'test "$t" -le {host_now + 600} && echo {nonce}-clock',
                      nonce + "-clock", None))


INSTALL_PROMPTS = (
    (r":", "", "Welcome to the MINIX 3 setup script"),
    (r"Keyboard type\? \[us-std\]", "us-std", None),
    (f"Type {device} to confirm:", device,
     f"UEFI setup will write MINIX and EFI partitions to {device}."),
    (r"How big do you want your /home to be in MB.*\]", "64", None),
    (r"64 MB Ok\? \[Y\]", "y", None),
    (r"Block size in kilobytes\? \[4\]", "4", None),
    (r"Interface choice\? \[2\]", "2", "2. Quit"),
)
if args.reinstall:
    INSTALL_PROMPTS = INSTALL_PROMPTS[:2] + (
        (f"Type {device} to confirm:", device,
         f"UEFI setup will reinstall MINIX and update the EFI partition on {device}."),
        (r"\(F\)ull or \(R\)einstall\? \[R\]", "F" if args.full_reinstall else "R",
         "existing /home will not be affected"),
        *((INSTALL_PROMPTS[5:6] if args.gpt else INSTALL_PROMPTS[3:6])
          if args.full_reinstall else ()),
        INSTALL_PROMPTS[-1],
    )
elif args.gpt:
    INSTALL_PROMPTS = INSTALL_PROMPTS[:2] + INSTALL_PROMPTS[3:6] + (
        (f"Type {device} to confirm:", device,
         f"UEFI setup will create GPT partitions on {device}."),
        INSTALL_PROMPTS[-1],
    )
REJECTION_MESSAGES = {
    "confirmation": "UEFI setup cancelled: target disk was not confirmed.",
    "partitioned": "UEFI setup refuses an unreadable or non-empty partition table.",
    "mounted": "UEFI setup refuses a mounted target disk.",
}
if reject == "confirmation":
    INSTALL_PROMPTS = INSTALL_PROMPTS[:2] + (
        (INSTALL_PROMPTS[2][0], f"/dev/c0d{1-slot}", INSTALL_PROMPTS[2][2]),
    )
elif reject:
    # Mounted/nonblank disks now fail the read-only preflight before prompts.
    INSTALL_PROMPTS = ()

installer_marker = nonce + "-setup-done"

# Host monotonic time: the guest RTC is not a reliable clock.
# Preserve the original limits for boot, authentication and short commands.
def positive_timeout(name, default):
    value = int(os.environ.get(name, default))
    if not 1 <= value <= 3600:
        raise ValueError(f"{name} must be between 1 and 3600 seconds")
    return value


BOOT_TIMEOUT = positive_timeout("MINIX_UEFI_BOOT_TIMEOUT", 300)
COMMAND_TIMEOUT = positive_timeout("MINIX_UEFI_COMMAND_TIMEOUT", 60)
POSIX_TIMEOUT = positive_timeout("MINIX_UEFI_POSIX_TIMEOUT", 300)
INTERACTIVE_TIMEOUT = max(COMMAND_TIMEOUT, 300)
INSTALL_TIMEOUT = positive_timeout("MINIX_UEFI_INSTALL_TIMEOUT", 900)


def command_timeout(check):
    if args.virtio_net_functional and check[1] == nonce + "-runtime":
        # Two bounded address acquisitions and DAD in this opt-in probe only.
        return positive_timeout("MINIX_VIRTIO_NETWORK_TIMEOUT", 180)
    if getattr(args, "nvme_root", False) and check[1] == nonce + "-runtime":
        return positive_timeout("MINIX_NVME_IO_TIMEOUT", 180)
    if args.runtime_check and check[1] == nonce + "-runtime":
        # Two bounded reseeding periods in the repeated-refresh case only.
        default = 540 if args.runtime_check == "service-refresh-repeat" else 300
        return positive_timeout("MINIX_RUNTIME_TIMEOUT", default)
    if re.search(r"/usr/tests/minix-posix/test(?:1|2|63)(?: |$)", check[0]):
        return POSIX_TIMEOUT
    if check[1].endswith(("-m06-passwd", "-m06-login")):
        return INTERACTIVE_TIMEOUT
    if getattr(args, "ahci_recovery", False) and check[1] == nonce + "-runtime":
        return positive_timeout("MINIX_AHCI_REFRESH_TIMEOUT", 240)
    return COMMAND_TIMEOUT


def collect_qmp():
    """Capture CPU and interrupt state before terminating QEMU."""
    report = {}
    try:
        with socket.socket(socket.AF_UNIX) as monitor:
            monitor.settimeout(5)
            monitor.connect(str(qmppath))
            with monitor.makefile("rwb", buffering=0) as stream:
                greeting = json.loads(stream.readline())
                if "QMP" not in greeting:
                    raise RuntimeError("Invalid QMP greeting")

                def command(name, args=None):
                    request = {"execute": name}
                    if args is not None:
                        request["arguments"] = args
                    stream.write((json.dumps(request) + "\n").encode())
                    while True:
                        raw = stream.readline()
                        if not raw:
                            raise RuntimeError("QMP closed")
                        msg = json.loads(raw)
                        if "error" in msg:
                            raise RuntimeError(str(msg["error"]))
                        if "return" in msg:
                            return msg["return"]

                command("qmp_capabilities")
                report["status"] = command("query-status")
                if args.runtime_check:
                    # Multiple live PC samples distinguish a stuck instruction
                    # from a running guest. Freeze for a coherent stack snapshot.
                    report["register_samples"] = []
                    for _ in range(3):
                        report["register_samples"].append(command(
                            "human-monitor-command", {"command-line": "info registers"}))
                        time.sleep(0.25)
                    command("stop")
                    report["frozen_status"] = command("query-status")
                    for name in ("x /32wx $esp", "x /16i $eip", "info registers"):
                        try:
                            report["frozen " + name] = command(
                                "human-monitor-command", {"command-line": name})
                        except (OSError, RuntimeError, ValueError) as error:
                            report["frozen " + name] = str(error)
                    # QEMU is deliberately left paused; the caller terminates it.
                for name in ("info registers", "info pic", "info irq", "info pci", "info mem", "info cpus"):
                    try:
                        report[name] = command("human-monitor-command", {"command-line": name})
                    except (OSError, RuntimeError, ValueError) as error:
                        report[name] = str(error)
    except (OSError, RuntimeError, ValueError) as error:
        report["error"] = str(error)
    (logdir / "uefi-timeout-qmp.json").write_text(json.dumps(report, indent=2) + "\n")
    print("QMP diagnostics: " + json.dumps(report), flush=True)


medium = ("USB RAM root AHCI controlled refresh" if args.ahci_recovery else "USB reinstall" if args.reinstall else f"installer refusal ({reject})" if reject else "USB RAM to SATA install" if args.usb_install else "install" if install else
          "native NVMe HDD" if args.nvme_root else "native USB HDD" if args.usb_root else "virtio HDD" if args.virtio else "installed SATA/AHCI HDD" if args.ahci else "installed HDD" if args.installed else
          "cdrom" if cd_boot else "hdd")
status = {"medium": medium, "gpt": args.gpt, "cpus": args.cpus, "runtime_check": args.runtime_check, "storage_only": args.storage_only, "login": False,
          "reason": "UEFI boot not completed",
          "completed_checks": [], "timings": [], "timeouts": {
              "boot": BOOT_TIMEOUT, "install": INSTALL_TIMEOUT, "command": COMMAND_TIMEOUT,
              "posix": POSIX_TIMEOUT, "interactive": INTERACTIVE_TIMEOUT}}
if reject:
    status["target_sha256_before"] = disk_sha256(target)
run_start = time.monotonic()
active = None
last_output = run_start
serial_bytes = 0


def start_timing(name, limit):
    global active
    now = time.monotonic()
    active = {"name": name, "start": now, "limit_seconds": limit,
              "start_serial_bytes": serial_bytes}
    print(f"START {name} (limit={limit}s)", flush=True)
    return now + limit


def finish_timing(result):
    global active
    if active is None:
        return
    row = {"name": active["name"], "result": result,
           "seconds": round(time.monotonic() - active["start"], 3),
           "limit_seconds": active["limit_seconds"],
           "serial_bytes": serial_bytes - active["start_serial_bytes"]}
    status["timings"].append(row)
    print("TIMING " + json.dumps(row), flush=True)
    active = None
with (logdir / "uefi-qemu.log").open("wb") as qlog, \
     (logdir / "uefi-serial.log").open("wb") as serial:
    proc = subprocess.Popen([
        "qemu-system-x86_64", "-machine",
        "q35,accel=tcg" if args.runtime_check else "pc,accel=tcg", "-cpu", "qemu64",
        "-m", str(args.runtime_memory) if args.runtime_check else "3072" if (args.usb_install or args.ahci_recovery) else "512",
        "-display", "none", "-no-reboot",
        # MINIX i386 cannot map BARs above 4 GiB. Ask OVMF to allocate
        # this modern PCI qualification's MMIO window below 4 GiB.
        *(["-fw_cfg", "name=opt/ovmf/X-PciMmio64Mb,string=0"]
          if args.virtio_modern else []),
        *(["-vga", "none"] if args.virtio_gpu or os.environ.get("MINIX_TEST_HEADLESS") == "1" else []),
        *(["-netdev", ("user,id=minixnet,restrict=on,ipv4=on,ipv6=on,"
                       "net=10.0.2.0/24,host=10.0.2.2,dhcpstart=10.0.2.42,"
                       "ipv6-net=fd00:6d69:6e69:78::/64,ipv6-host=fd00:6d69:6e69:78::2"
                       if args.virtio_net_functional else "user,id=minixnet,restrict=on"),
           "-device", f"virtio-net-pci,netdev=minixnet,{virtio_mode}"]
          if args.virtio_net else ["-nic", "none"]),
        *(["-object", "rng-random,id=minixrng,filename=/dev/urandom",
           "-device", f"virtio-rng-pci,rng=minixrng,{virtio_mode}"]
          if args.virtio_rng else []),
        *(["-drive", f"file={scsi_scratch},format=raw,if=none,id=minixscratch",
           "-device", f"virtio-scsi-pci,id=minixscsi,{virtio_mode}",
           "-device", "scsi-hd,bus=minixscsi.0,drive=minixscratch,scsi-id=0,lun=0"]
          if scsi_scratch else []),
        *(["-fsdev", f"local,id=minixexport,path={p9_export},security_model=none,readonly=on",
           "-device", f"virtio-9p-pci,fsdev=minixexport,mount_tag=minix-ro,{virtio_mode}"]
          if p9_export else []),
        *fs_options,
        *snd_options,
        *(["-device", f"virtio-gpu-pci,id=fixturegpu,max_outputs=1,xres={gpu_width},yres={gpu_height},disable-legacy=on,disable-modern=off"]
          if args.virtio_gpu else []),
        *(["-chardev", f"socket,id=minixvc,path={vc_socket},server=on,wait=off",
           "-device", f"virtio-serial-pci,id=minixvcserial,{virtio_mode}",
           "-device", "virtconsole,bus=minixvcserial.0,chardev=minixvc"]
          if vc_socket is not None else []),
        *(["-device", "virtio-keyboard-pci,disable-legacy=on,disable-modern=off"]
          if args.virtio_input else []),
        *(["-device", "virtio-mouse-pci,disable-legacy=on,disable-modern=off"]
          if args.virtio_mouse else []),
        *(["-device", "virtio-tablet-pci,disable-legacy=on,disable-modern=off"]
          if args.virtio_tablet else []),
        "-smp", str(args.cpus),
        *(["-no-shutdown"] if args.runtime_check or args.poweroff else []),
        "-drive", f"if=pflash,format=raw,readonly=on,file={code}",
        "-drive", f"if=pflash,format=raw,file={variables}",
        *medium_args,
        "-chardev", f"socket,id=console,path={sockpath},server=on,wait=on",
        "-serial", "chardev:console",
        "-qmp", f"unix:{qmppath},server=on,wait=off",
        "-d", "int,cpu_reset" if os.environ.get("MINIX_QEMU_IRQ_TRACE") == "1"
        and not args.runtime_check else "guest_errors,cpu_reset",
        "-D", str(logdir / "uefi-cpu-reset.log"),
    ], stdout=qlog, stderr=subprocess.STDOUT)
    phase = "boot"
    try:
        until = time.monotonic() + 15
        while not sockpath.exists():
            if proc.poll() is not None or time.monotonic() > until:
                raise RuntimeError("QEMU serial socket not available")
            time.sleep(.1)
        with socket.socket(socket.AF_UNIX) as channel:
            channel.connect(str(sockpath))
            channel.settimeout(1)
            phase, index, seen = "boot", 0, ""
            interaction = None
            installer_index = 0
            deadline = start_timing("boot", BOOT_TIMEOUT)
            next_heartbeat = time.monotonic() + 30
            while time.monotonic() < deadline:
                now = time.monotonic()
                if now >= next_heartbeat:
                    print(f"PROGRESS {active['name']}: elapsed={now - active['start']:.1f}s "
                          f"serial_idle={now - last_output:.1f}s "
                          f"serial_bytes={serial_bytes - active['start_serial_bytes']}",
                          flush=True)
                    next_heartbeat = now + 30
                if proc.poll() is not None:
                    raise RuntimeError(f"QEMU exited: {proc.returncode}")
                try:
                    data = channel.recv(8192)
                except socket.timeout:
                    continue
                if not data:
                    raise RuntimeError("QEMU serial closed")
                last_output = time.monotonic()
                serial_bytes += len(data)
                serial.write(data)
                serial.flush()
                seen += data.decode("ascii", "replace")
                clean = re.sub(r"\x1b\[[0-?]*[ -/]*[@-~]", "", seen).replace("\r", "")
                current = clean.rsplit("\n", 1)[-1].strip()
                fatal_pattern = r"ERROR: ABORTING BOOT|MINIX startup failure:|kernel panic:|core system service died:"
                if args.runtime_check != "isolation":
                    fatal_pattern += r"|VM: pagefault: SIGSEGV"
                fatal = re.search(fatal_pattern, clean)
                if fatal:
                    # Do not terminate as soon as the first serial fragment
                    # matches SIGSEGV: VM emits the endpoint, address and
                    # stacktrace after the prefix. This is diagnostic only,
                    # bounded in time and bytes, and never accepts a crash.
                    capture_until = time.monotonic() + 2.0
                    extra_bytes = 0
                    while time.monotonic() < capture_until and extra_bytes < 32768:
                        channel.settimeout(min(0.25, max(0.01,
                            capture_until - time.monotonic())))
                        try:
                            part = channel.recv(min(8192, 32768 - extra_bytes))
                        except socket.timeout:
                            continue
                        except OSError:
                            break
                        if not part:
                            break
                        serial.write(part)
                        serial.flush()
                        seen += part.decode("ascii", "replace")
                        extra_bytes += len(part)
                        serial_bytes += len(part)
                    clean = re.sub(r"\x1b\[[0-?]*[ -/]*[@-~]", "", seen).replace("\r", "")
                    status["fatal_output"] = clean[fatal.start():fatal.start()+4096]
                    collect_qmp()
                    raise RuntimeError("MINIX guest failure during " + phase)
                if args.ahci and phase == "boot" and "couldn't open device to fsck" in clean:
                    collect_qmp()
                    raise RuntimeError("AHCI boot could not open the root device for fsck")
                if phase == "boot" and re.fullmatch(r"(?:[\w.-]+ )?login:", current, re.I):
                    # Keep diagnostics using historical images compatible; all
                    # newly built images in CI must prove the native handoff.
                    if os.environ.get("MINIX_REQUIRE_UEFI_ACPI") == "1":
                        match = re.search(
                            r"(?m)^ACPI: UEFI RSDP, (XSDT|RSDT), ([1-9][0-9]*) valid tables$", clean)
                        if (not match or
                                "WARNING : Cannot configure ACPI" in clean):
                            raise RuntimeError("native UEFI ACPI table discovery not verified")
                        status["acpi"] = {"source": "UEFI", "root": match.group(1),
                                          "tables": int(match.group(2))}
                    if os.environ.get("MINIX_REQUIRE_RTC") == "1":
                        if "RTC initialization failed; using fallback date" in clean:
                            raise RuntimeError("guest clock fell back to the fixed 2013 date")
                        status["clock_source"] = ("UEFI firmware" if
                            "MINIX boot: using UEFI firmware clock" in clean else "RTC")
                    if args.require_acpi_service and "ACPI: ACPI enabled" not in clean:
                        raise RuntimeError("userspace ACPI service did not initialize")
                    if args.virtio and "defaulting to using found virtio device" not in clean:
                        raise RuntimeError("VirtIO block selection not confirmed")
                    if (args.installed and not args.runtime_check and
                            root_handoff not in clean):
                        raise RuntimeError("installed root was not resolved by its disk identity")
                    finish_timing("PASS")
                    phase, seen = "auth", ""
                    deadline = start_timing("root-auth", COMMAND_TIMEOUT)
                    channel.sendall(b"root\r")
                elif phase == "auth" and re.fullmatch(r"(?:minix)?#", current):
                    if args.nvme_root:
                        status["nvme_io_before"] = nvme_block_counters(qmppath)
                    finish_timing("PASS")
                    interaction = AccountConversation(checks[index])
                    phase, seen = "command", ""
                    deadline = start_timing(checks[index][1], command_timeout(checks[index]))
                    channel.sendall((checks[index][0] + "\r").encode())
                elif phase == "installer":
                    if any(msg in clean for msg in ("Archive name >", "Extraction failed:",
                                                      "Cannot verify existing /home",
                                                      "Setup aborted before disk selection")):
                        raise RuntimeError("installer archive failure")
                    if installer_index < len(INSTALL_PROMPTS):
                        prompt, reply, context = INSTALL_PROMPTS[installer_index]
                        if re.fullmatch(prompt, current):
                            if reply is None:
                                regions = re.findall(r"\[(\d+)\] +In use by MINIX\b", clean)
                                if len(regions) != 1:
                                    raise RuntimeError("expected exactly one existing MINIX partition")
                                reply = regions[0]
                            if context is not None and context not in clean:
                                raise RuntimeError(f"Unexpected installer context for {prompt}")
                            status.setdefault("installer_prompts", []).append(current)
                            installer_index += 1
                            seen = ""
                            channel.sendall((reply + "\r").encode())
                            continue
                    if reject and re.fullmatch(f"Type {device} to confirm:", current):
                        raise RuntimeError(f"Unexpected confirmation prompt for {reject}")
                    if re.fullmatch(r"(?:minix)?#", current):
                        lines = clean.splitlines()
                        if reject:
                            if (installer_index != len(INSTALL_PROMPTS) or
                                    installer_marker + "-1" not in lines or
                                    REJECTION_MESSAGES[reject] not in lines):
                                raise RuntimeError(f"UEFI installer did not refuse {reject} as expected")
                            status.update(login=True, refusal=reject,
                                          reason=f"UEFI setup rejected {reject} with exit status 1")
                            finish_timing("PASS")
                            break
                        completion = f"UEFI system partition installed and verified on {esp_device}."
                        if (installer_index != len(INSTALL_PROMPTS) or
                                installer_marker not in lines or completion not in clean):
                            raise RuntimeError("UEFI installer returned without completing all steps")
                        status.update(login=True, installer_completed=True,
                                      reason=completion)
                        finish_timing("PASS")
                        break
                elif phase == "command" and (reply := interaction.reply(clean, current)) is not None:
                    channel.sendall((reply + "\r").encode())
                    seen = ""
                    # Do not let repeated interaction renew the absolute deadline.
                elif phase == "command" and re.fullmatch(r"(?:minix)?#", current):
                    command, marker, output = checks[index]
                    lines = clean.splitlines()
                    if marker in lines and (output is None or re.search(output, "\n".join(lines[:lines.index(marker)]))):
                        if marker in vc_ready:
                            if vc_channel is None:
                                vc_channel = socket.socket(socket.AF_UNIX)
                                vc_channel.settimeout(10)
                                vc_channel.connect(str(vc_socket))
                            vc_channel.settimeout(10)
                            vc_channel.sendall(vc_ready[marker])
                        if marker in vc_replies:
                            if vc_channel is None:
                                raise RuntimeError("VirtIO console reply before private socket readiness")
                            attempt, challenge, reply = vc_replies[marker]
                            console_reply(vc_channel, challenge, reply)
                            status.setdefault("virtio_console_roundtrips", []).append(attempt)
                        if marker in vk_nodes:
                            attempt = vk_nodes[marker]
                            vk_selected[attempt] = keyboard_node(lines[:lines.index(marker)])
                        if marker in vk_inject:
                            qmp_key(qmppath, vk_inject[marker])
                        if marker in vk_captures:
                            attempt, hid = vk_captures[marker]
                            if attempt not in vk_selected:
                                raise RuntimeError("VirtIO keyboard capture before new node selection")
                            keyboard_events(lines[:lines.index(marker)], vk_selected[attempt], hid)
                            status.setdefault("virtio_keyboard_captures", []).append(attempt)
                        if marker in vm_nodes:
                            attempt = vm_nodes[marker]
                            vm_selected[attempt] = (tablet_node if args.virtio_tablet else mouse_node)(lines[:lines.index(marker)])
                        if marker in vm_inject:
                            (qmp_tablet if args.virtio_tablet else qmp_mouse)(qmppath, vm_inject[marker])
                        if marker in vm_captures:
                            attempt = vm_captures[marker]
                            if attempt not in vm_selected:
                                raise RuntimeError("VirtIO mouse capture before new node selection")
                            (tablet_events if args.virtio_tablet else mouse_events)(lines[:lines.index(marker)], vm_selected[attempt], attempt)
                            status.setdefault("virtio_tablet_captures" if args.virtio_tablet else "virtio_mouse_captures", []).append(attempt)
                        if marker in gpu_captures:
                            attempt = gpu_captures[marker]
                            size = gpu_capture(qmppath, logdir, attempt, gpu_profile)
                            status.setdefault("virtio_gpu_captures", []).append({"attempt": attempt, "size": size})
                        status["completed_checks"].append(command)
                        finish_timing("PASS")
                        index += 1
                        if index == len(checks) and install:
                            phase, seen = "installer", ""
                            if reject:
                                # Confirmation follows media validation, just as a normal install.
                                # Early mounted/nonblank refusals remain short checks.
                                deadline = start_timing(f"uefi-reject-{reject}",
                                    INSTALL_TIMEOUT if reject == "confirmation" else COMMAND_TIMEOUT)
                                cmd = (f'setup -E {device}; rc=$?; '
                                       f'sync && echo {installer_marker}-$rc')
                            else:
                                deadline = start_timing("uefi-setup", INSTALL_TIMEOUT)
                                setup_cmd = f"setup -U {device}" if args.reinstall else setup_install
                                cmd = f"{setup_cmd} && sync && test -d /mnt && echo {installer_marker}"
                            channel.sendall((cmd + "\r").encode())
                            continue
                        if index == len(checks):
                            if args.nvme_root:
                                status["nvme_io_after"] = nvme_block_counters(qmppath)
                                status["nvme_io_delta"] = require_io(status["nvme_io_before"],
                                                                     status["nvme_io_after"])
                            if args.poweroff:
                                verify_poweroff(qmppath, channel, serial=serial)
                                status["poweroff"] = "guest-shutdown"
                            status.update(login=True, reason="OVMF native UEFI root login and all commands passed")
                            break
                        interaction = AccountConversation(checks[index])
                        seen = ""
                        deadline = start_timing(checks[index][1], command_timeout(checks[index]))
                        channel.sendall((checks[index][0] + "\r").encode())
                    else:
                        status["failed_check"] = command
                        raise RuntimeError(f"UEFI command returned without expected result: {command}")
            if not status["login"]:
                if phase == "command":
                    status["failed_check"] = checks[index][0]
                finish_timing("TIMEOUT")
                collect_qmp()
                raise RuntimeError(f"Timeout in UEFI phase {phase}; checks passed {index}")
    except (OSError, RuntimeError) as error:
        status["reason"] = str(error)
        if active is not None and phase == "command":
            status.setdefault("failed_check", checks[index][0])
        finish_timing("FAIL")
    finally:
        if vc_channel is not None:
            vc_channel.close()
        if args.runtime_check:
            status["qemu_returncode_before_cleanup"] = proc.poll()
            if not status["login"] and not (logdir / "uefi-timeout-qmp.json").exists():
                collect_qmp()
        status["seconds"] = round(time.monotonic() - run_start, 3)
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=10)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
        sockpath.unlink(missing_ok=True)
        qmppath.unlink(missing_ok=True)
if spare is not None:
    # QEMU has exited; compare all bytes, not just the partition table/canary.
    status["spare_sha256_before"] = spare_before
    status["spare_sha256_after"] = disk_sha256(spare)
    status["spare_unchanged"] = spare_before == status["spare_sha256_after"]
    if not status["spare_unchanged"]:
        status.update(login=False, reason="Unrelated raw disk was modified")
if install and args.gpt and status["login"]:
    try:
        gpt_result = inspect_gpt_image(target)
        status["esp_guid"] = gpt_result.esp_guid
        status["gpt_metadata_sha256"] = gpt_result.metadata_hash.hex()
    except (RuntimeError, OSError) as error:
        status.update(login=False, reason=str(error))
if args.reinstall and status["login"]:
    try:
        after = efi_identity(target)
        if after[0] != identity[0]:
            raise RuntimeError("reinstall changed disk identity or partition metadata")
        if args.upgrade_from and after[1] == identity[1]:
            raise RuntimeError("different release did not change ESP; check the input images")
        marker = "absent" if args.full_reinstall else nonce
        boot_disk("after", 0, marker)
        boot_disk("moved", 1, marker)
        boot_disk("moved-third", 3, marker)
    except (RuntimeError, subprocess.CalledProcessError) as error:
        status.update(login=False, reason=str(error))
if reject:
    # Read the entire raw device only after QEMU exits, including the area
    # between the partition tables. Never run this assertion on a snapshot.
    status["target_sha256_after"] = disk_sha256(target)
    status["target_unchanged"] = status["target_sha256_before"] == status["target_sha256_after"]
    if not status["target_unchanged"]:
        status.update(login=False, reason=f"Raw target changed during {reject} refusal test")
    elif status["login"]:
        status["reason"] += "; full raw image unchanged"
if args.ahci_recovery:
    if status["login"]:
        try:
            status["ahci_scratch_sha256"] = verify_scratch(recovery_disk, nonce)
            status["ahci_refresh"] = "RS returned and pre/post-refresh data verified"
        except (RuntimeError, OSError) as error:
            status.update(login=False, reason=str(error))
    recovery_directory.cleanup()
if args.virtio_net_functional and status["login"]:
    status["virtio_network_functional"] = "DHCPv4, static IPv6, SLAAC and isolated gateway reachability"
if args.virtio_rng and status["login"]:
    whole_console = (logdir / "uefi-serial.log").read_text(errors="replace")
    mode = "modern" if args.virtio_modern else "legacy"
    if (whole_console.count(f"virtio_rng: ready ({mode} PCI)") < 2 or
            len(re.findall(r"virtio_rng: delivered [1-9][0-9]* device bytes to random pool",
                           whole_console)) < 2):
        status.update(login=False, reason="VirtIO RNG completion/pool-delivery on both starts not observed")
    else:
        status["virtio_rng"] = "two starts, device completion and zero-credit pool ingress, read and stop"
if scsi_scratch is not None and status["login"]:
    payload = (nonce + "-scsi").encode("ascii")
    with scsi_scratch.open("rb") as disk:
        actual = disk.read(512)
        unexpected = any(disk.read(32 * 1024 * 1024))
    if actual != payload.ljust(512, b"\0") or unexpected:
        status.update(login=False, reason="VirtIO-SCSI host scratch bytes did not persist exactly")
    else:
        status["virtio_scsi"] = "guest write/read/close and exact host scratch image persistence"
if p9_export is not None and status["login"]:
    if ((p9_export / "test-file").read_text() != nonce + "-p9\n" or
            (p9_export / "new-file").exists() or not (p9_export / "link").is_symlink()):
        status.update(login=False, reason="VirtIO 9P isolated host export unexpectedly changed")
    else:
        status["virtio_9p"] = "two guest mount/read/metadata/unmount cycles, write/link denied"
if args.virtio_gpu and status["login"]:
    whole_console = (logdir / "uefi-serial.log").read_text(errors="replace")
    try:
        status["virtio_gpu"] = gpu_qualification(status, whole_console, nonce, gpu_profile)
        status["virtio_gpu_resolution"] = [gpu_width, gpu_height]
    except ValueError as error:
        status.update(login=False, reason=str(error))
if args.virtio_snd and status["login"]:
    whole_console = (logdir / "uefi-serial.log").read_text(errors="replace")
    try:
        status["virtio_snd"] = snd_qualification(status, whole_console, nonce)
    except ValueError as error:
        status.update(login=False, reason=str(error))
if args.virtio_fs and status["login"]:
    whole_console = (logdir / "uefi-serial.log").read_text(errors="replace")
    try:
        status["virtio_fs"] = fs_qualification(status, whole_console, nonce)
    except ValueError as error:
        status.update(login=False, reason=str(error))
if vc_socket is not None and status["login"]:
    whole_console = (logdir / "uefi-serial.log").read_text(errors="replace")
    mode = "modern" if args.virtio_modern else "legacy"
    if (status.get("virtio_console_roundtrips") != [1, 2] or
            whole_console.count(f"virtio_console: ready ({mode} PCI)") < 2):
        status.update(login=False, reason="VirtIO console restart and both private socket replies not observed")
    else:
        status["virtio_console"] = CONSOLE_RECEIPT
if args.virtio_input and status["login"]:
    whole_console = (logdir / "uefi-serial.log").read_text(errors="replace")
    if (status.get("virtio_keyboard_captures") != [1, 2] or
            len(re.findall(r"virtio_input: instance 0 ready, types 0x1, [1-9][0-9]* event slots", whole_console)) < 2):
        status.update(login=False, reason="VirtIO keyboard restart and both private event captures not observed")
    else:
        status["virtio_keyboard_nodes"] = vk_selected
        status["virtio_input"] = KEYBOARD_RECEIPT
if args.virtio_mouse and status["login"]:
    whole_console = (logdir / "uefi-serial.log").read_text(errors="replace")
    if (status.get("virtio_mouse_captures") != [1, 2] or
            len(re.findall(r"virtio_input: instance 0 ready, types 0x2, [1-9][0-9]* event slots", whole_console)) < 2):
        status.update(login=False, reason="VirtIO mouse restart and both private event captures not observed")
    else:
        status["virtio_mouse_nodes"] = vm_selected
        status["virtio_mouse"] = MOUSE_RECEIPT
if args.virtio_tablet and status["login"]:
    whole_console = (logdir / "uefi-serial.log").read_text(errors="replace")
    if (status.get("virtio_tablet_captures") != [1, 2] or
            len(re.findall(r"virtio_input: instance 0 ready, types 0x2, [1-9][0-9]* event slots", whole_console)) < 2):
        status.update(login=False, reason="VirtIO tablet restart and both private event captures not observed")
    else:
        status["virtio_tablet_nodes"] = vm_selected
        status["virtio_tablet"] = TABLET_RECEIPT
if device_fixture is not None:
    device_fixture.cleanup()
if args.virtio_modern and status["login"]:
    whole_console = (logdir / "uefi-serial.log").read_text(errors="replace")
    expected = []
    if args.virtio:
        expected.append(r"virtio-blk: VirtIO 1\.x modern PCI transport")
    if args.virtio_net:
        expected.append(r"vio[0-9]+: VirtIO 1\.x modern PCI transport")
    if not all(re.search(marker, whole_console) for marker in expected):
        status.update(login=False, reason="Native modern VirtIO driver marker not observed")
    else:
        status["virtio_transport"] = "modern-only PCI; requested device checks passed"
(logdir / "uefi-boot-status.json").write_text(json.dumps(status, indent=2) + "\n")
print(json.dumps(status), flush=True)
if not status["login"]:
    for name in ("uefi-serial.log", "uefi-qemu.log", "uefi-cpu-reset.log"):
        print(f"--- {name} (tail) ---", flush=True)
        log = logdir / name
        if log.exists():
            with log.open("rb") as stream:
                stream.seek(max(0, log.stat().st_size - 6000))
                print(stream.read().decode("utf-8", errors="replace"), flush=True)
        else:
            print("(missing)", flush=True)
if "GITHUB_STEP_SUMMARY" in os.environ:
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
        summary.write("\n### Native x64 UEFI " + medium + " test\n\n" + status["reason"] + "\n")
        summary.write("\n| Check | Result | Seconds | Limit (s) | Serial bytes |\n"
                      "| --- | --- | ---: | ---: | ---: |\n")
        for row in status["timings"]:
            summary.write(f"| {row['name']} | {row['result']} | {row['seconds']} | "
                          f"{row['limit_seconds']} | {row['serial_bytes']} |\n")
sys.exit(0 if status["login"] else 1)
