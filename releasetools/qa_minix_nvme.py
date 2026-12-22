#!/usr/bin/env python3
"""Opt-in native NVMe test on a published CI HDD artifact (never host disks)."""
import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

IMAGE = "minix_x86_uefi.img"


def regular(path):
    if not path.is_file() or path.is_symlink() or not path.stat().st_size:
        raise ValueError(f"not a nonempty regular file: {path}")
    return path


def digest(path):
    h = hashlib.sha256()
    with regular(path).open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def expected_hash(manifest):
    regular(manifest)
    if manifest.stat().st_size > 65536:
        raise ValueError("unexpectedly large raw checksum manifest")
    matches = []
    for line in manifest.read_text(encoding="ascii").splitlines():
        # sha256sum-generated names have two spaces (or space-star).
        match = re.fullmatch(r"([0-9a-f]{64}) [ *](.+)", line)
        if not match:
            raise ValueError("invalid SHA256SUMS.raw line")
        if match[2] == IMAGE:
            matches.append(match[1])
    if len(matches) != 1:
        raise ValueError("missing or duplicate raw UEFI HDD checksum")
    return matches[0]


def extract_image(artifact, image):
    expected = expected_hash(artifact / "SHA256SUMS.raw")
    with gzip.open(regular(artifact / (IMAGE + ".gz")), "rb") as source, image.open("xb") as target:
        shutil.copyfileobj(source, target, 1024 * 1024)
    if digest(image) != expected:
        raise ValueError("raw UEFI HDD SHA256 mismatch")
    return expected


def validate_report(path):
    report = json.loads(regular(path).read_text())
    if not isinstance(report, dict):
        raise ValueError("invalid guest report")
    delta = report.get("nvme_io_delta", {})
    if not isinstance(delta, dict):
        raise ValueError("invalid NVMe I/O report")
    if report.get("login") is not True or report.get("medium") != "native NVMe HDD" or not all(
            type(delta.get(key)) is int and delta[key] > 0 for key in ("rd_bytes", "wr_bytes")):
        raise ValueError("guest login and NVMe I/O were not both proven")
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("artifact", "code", "variables", "out"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--source-sha", required=True, help="published artifact's full Git commit")
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9a-f]{40}", args.source_sha):
        parser.error("--source-sha must be a full lowercase commit SHA")
    args.out.mkdir(parents=True, exist_ok=False)
    report = {"source_sha": args.source_sha, "result": "FAIL"}
    try:
        # Filesystem paths only. Copy the variable store before QEMU can
        # modify it; the large raw base stays in disposable scratch.
        code = regular(args.code.resolve(strict=True))
        variables = regular(args.variables.resolve(strict=True))
        with tempfile.TemporaryDirectory(prefix="nvme-probe-", dir=args.out.parent) as tmp:
            image = Path(tmp) / IMAGE
            before = extract_image(args.artifact, image)
            report["raw_sha256"] = before
            nvram = Path(tmp) / "vars.fd"
            shutil.copyfile(variables, nvram)
            harness = Path(__file__).with_name("test_minix_uefi.py")
            try:
                with (args.out / "host.log").open("w") as log:
                    result = subprocess.run(
                        [sys.executable, str(harness), "--nvme-root", "--storage-only", str(image), str(code),
                         str(nvram), str(args.out / "guest")],
                        stdout=log, stderr=subprocess.STDOUT,
                        env={**os.environ, "MINIX_TEST_HEADLESS": "1",
                             "MINIX_REQUIRE_UEFI_ACPI": "1", "MINIX_REQUIRE_RTC": "1"})
            finally:
                report["raw_image_unchanged"] = digest(image) == before
                if not report["raw_image_unchanged"]:
                    raise ValueError("snapshot base was modified")
            if result.returncode:
                raise RuntimeError(f"native NVMe guest probe failed ({result.returncode}); see host.log")
            guest = validate_report(args.out / "guest" / "uefi-boot-status.json")
            report.update(result="PASS", nvme_io_delta=guest["nvme_io_delta"])
    except (OSError, EOFError, ValueError, RuntimeError) as error:
        report["error"] = str(error)
    (args.out / "summary.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report), flush=True)
    return int(report["result"] != "PASS")


if __name__ == "__main__":
    sys.exit(main())
