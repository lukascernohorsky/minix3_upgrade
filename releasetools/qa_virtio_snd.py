"""Bounded silent PCM qualification for a private modern VirtIO Sound device."""
import re

RECEIPT = "two private VirtIO Sound PCM playback/capture cycles and clean restart"


def qemu_options(version):
    match = re.match(r"QEMU emulator version ([0-9]+)\.([0-9]+)\.", version)
    if not match or tuple(map(int, match.groups())) < (9, 2):
        raise ValueError("VirtIO Sound requires QEMU >= 9.2 (PCM_INFO used length)")
    return ["-audiodev", "none,id=fixturesnd",
            "-device", "virtio-sound-pci,audiodev=fixturesnd,streams=2,disable-legacy=on,disable-modern=off"]


def guest_plan(nonce):
    if not re.fullmatch(r"uefi[0-9a-f]{8}", nonce):
        raise ValueError("invalid sound fixture nonce")
    device = "/dev/" + nonce + "-snd"
    prefix = "/tmp/" + nonce + "-snd"
    checks = []

    def step(label, command):
        marker = nonce + "-snd-" + label
        command += " && echo " + marker
        if len(command.encode("ascii")) > 240:
            raise ValueError("sound command exceeds serial canonical limit")
        checks.append((command, marker, None))

    step("node", f"test -x /service/virtio_snd && ! ( : < /dev/audio ) 2>/dev/null && test ! -e {device} && mknod {device} c 13 0 && chmod 600 {device}")
    step("reference", f"test ! -e {prefix}.ref && (umask 077 && dd if=/dev/zero of={prefix}.ref bs=3840 count=2) && test $(wc -c < {prefix}.ref) -eq 7680")
    for attempt in (1, 2):
        capture = f"{prefix}.{attempt}"
        step(f"{attempt}-start", f"minix-service up /service/virtio_snd -dev {device}")
        step(f"{attempt}-play", f"dd if={prefix}.ref of={device} bs=3840 count=2")
        step(f"{attempt}-capture", f"test ! -e {capture} && (umask 077 && dd if={device} of={capture} bs=3840 count=2) && test $(wc -c < {capture}) -eq 7680")
        step(f"{attempt}-compare", f"cmp {prefix}.ref {capture}")
        step(f"{attempt}-stop", f"minix-service down virtio_snd && rm {capture} && test ! -e {capture}")
    step("cleanup", f"rm {prefix}.ref {device} && test ! -e {device} && test ! -e {prefix}.ref")
    return checks


def qualification(status, serial, nonce):
    plan = guest_plan(nonce)
    completed = status.get("completed_checks", [])
    if not all(completed.count(command) == 1 for command, _, _ in plan):
        raise ValueError("VirtIO Sound incomplete guest PCM checks")
    if len(re.findall(r"(?m)^virtio_snd: PCM 48000 S16, playback 1 capture 1\r?$", serial)) != 2:
        raise ValueError("VirtIO Sound did not announce both PCM directions twice")
    return RECEIPT
