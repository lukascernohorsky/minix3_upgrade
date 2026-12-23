#!/usr/bin/env python3
"""Check bhyve launcher command lines without requiring FreeBSD or root."""
import os
from pathlib import Path
import subprocess
import tempfile

launcher = Path(__file__).with_name("boot_minix_bhyve.sh").resolve()
with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    firmware = root / "BHYVE_UEFI.fd"
    firmware.touch()
    image = root / "source.raw"
    image.write_bytes(b"untouched source")
    for name, body in {
        "uname": "echo FreeBSD",
        "id": "echo 0",
        "ifconfig": 'test "$1" = tap7',
        "bhyve": 'printf "%s\\n" "$@" > "$QA_ROOT/args"; exit "${QA_EXIT:-0}"',
        "bhyvectl": 'printf "%s\\n" "$@" > "$QA_ROOT/cleanup"',
    }.items():
        helper = root / name
        helper.write_text("#!/bin/sh\n" + body + "\n")
        helper.chmod(0o755)
    env = dict(os.environ, PATH=f"{root}:{os.environ['PATH']}", QA_ROOT=str(root),
               MINIX_BHYVE_TAP="")
    cmd = ["sh", str(launcher), str(image), str(firmware)]
    for args, transport, cpus, status in (
        ([], "virtio-blk", "1", 0),
        (["4", "ahci-hd"], "ahci-hd", "4", 7),
    ):
        result = subprocess.run(cmd + args, env=dict(env, QA_EXIT=str(status)),
                                check=False, capture_output=True)
        assert result.returncode == status
        argv = (root / "args").read_text().splitlines()
        assert argv[argv.index("-c") + 1] == cpus
        disk = next(s for s in argv if s.startswith(f"3,{transport},")).split(",", 2)[2]
        assert Path(disk) != image and not Path(disk).exists()
        assert (root / "cleanup").read_text().splitlines() == ["--destroy", f"--vm={argv[-1]}"]
        assert image.read_bytes() == b"untouched source"
    result = subprocess.run(cmd, env=dict(env, MINIX_BHYVE_TAP="tap7"),
                            check=False, capture_output=True)
    assert result.returncode == 0
    assert "4,virtio-net,tap7" in (root / "args").read_text().splitlines()
    assert image.read_bytes() == b"untouched source"
    for bad in ("tap7,extra", "bridge0", "tap8"):
        (root / "args").unlink(missing_ok=True)
        assert subprocess.run(cmd, env=dict(env, MINIX_BHYVE_TAP=bad),
                              check=False, capture_output=True).returncode == 2
        assert not (root / "args").exists()
    (root / "args").unlink(missing_ok=True)
    assert subprocess.run(cmd + ["1", "unsupported"], env=env,
                          check=False, capture_output=True).returncode == 2
    assert not (root / "args").exists()
print("bhyve launcher: default VirtIO, selectable AHCI, cleanup, and validation passed")
