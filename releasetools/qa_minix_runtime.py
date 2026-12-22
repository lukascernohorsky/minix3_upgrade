#!/usr/bin/env python3
"""Run independent, opt-in system tests against existing disposable snapshots."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys


def cases(args):
    installed = ["--installed", "--ahci"]
    probes = ["static-compile", "cxx-compile", "parallel-vm", "service-refresh"]
    if not args.additional_only:
        probes = ["vm-prefix", "vm-range", "vm-unmap-ownership", "ldd-cc",
                  "cc-version", "compile-run", "isolation"] + probes
    for probe in probes:
        yield probe, [*installed, "--runtime-check", probe], args.installed
    yield "rs-crash-recovery", [*installed, "--runtime-check", "rs-crash-recovery"], args.installed
    yield "acpi-poweroff", [*installed, "--storage-only", "--poweroff"], args.installed
    if args.acpi_service:
        yield "acpica-service", [*installed, "--storage-only", "--require-acpi-service"], args.installed
    if args.smp:
        for count in (2, 4, 8):
            yield f"smp-{count}", [*installed, "--storage-only", "--cpus", str(count)], args.installed
        yield "smp-poweroff-2", [*installed, "--storage-only", "--cpus", "2",
                                 "--poweroff"], args.installed
        yield "vm-smp-4", [*installed, "--runtime-check", "vm-smp", "--cpus", "4"], args.installed
        yield "service-refresh-repeat-smp-2", [*installed, "--runtime-check", "service-refresh-repeat",
                                               "--cpus", "2"], args.installed
        yield "parallel-vm-smp-4", [*installed, "--runtime-check", "parallel-vm",
                                    "--cpus", "4"], args.installed
    if args.virtio:
        yield "virtio-block", ["--virtio"], args.prebuilt
        yield "virtio-net", [*installed, "--storage-only", "--virtio-net"], args.installed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("installed", "prebuilt", "code", "variables", "out"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--additional-only", action="store_true",
                        help="omit probes already run by the full USB installation suite")
    parser.add_argument("--smp", action="store_true")
    parser.add_argument("--virtio", action="store_true")
    parser.add_argument("--acpi-service", action="store_true",
                        help="requires an image built with MINIX_EFI_ACPI_SERVICE=1")
    args = parser.parse_args()
    for path in (args.installed, args.prebuilt, args.code, args.variables):
        if not path.is_file() or path.is_symlink():
            parser.error(f"not a regular input file: {path}")
    args.out.mkdir(parents=True, exist_ok=False)
    harness = Path(__file__).with_name("test_minix_uefi.py")
    results = []
    for name, options, image in cases(args):
        dest = args.out / name
        dest.mkdir()
        nvram = dest / "vars.fd"
        shutil.copyfile(args.variables, nvram)
        with (dest / "host.log").open("w") as log:
            proc = subprocess.run(
                [sys.executable, str(harness), *options, str(image), str(args.code),
                 str(nvram), str(dest / "guest")], stdout=log, stderr=subprocess.STDOUT,
                env={**os.environ, "MINIX_REQUIRE_UEFI_ACPI": "1", "MINIX_REQUIRE_RTC": "1"})
        results.append({"case": name, "exit": proc.returncode})
        (args.out / "summary.json").write_text(json.dumps(results, indent=2) + "\n")
        print(name, "PASS" if proc.returncode == 0 else "FAIL", flush=True)
    return int(any(r["exit"] != 0 for r in results))


if __name__ == "__main__":
    sys.exit(main())
