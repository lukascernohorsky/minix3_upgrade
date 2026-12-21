#!/usr/bin/env python3
"""Exercise the production ramdisk rc's ACPI/PCI ordering without services."""

from pathlib import Path
import shlex
import subprocess
import sys
import tempfile


root = Path(__file__).resolve().parents[1]
rc = Path(sys.argv[1]) if len(sys.argv) > 1 else root / "minix/drivers/storage/ramdisk/rc"
source = rc.read_text()
boundary = "\n\tminix-service -c up /service/input"
assert source.count(boundary) == 1
assert source.count("ACPI=/service/acpi") == 1
prefix = source.split(boundary)[0] + "\nfi\n"


def run(arch, binary, fail=False):
    arg = shlex.quote(str(binary))
    stub = f"""sysenv() {{
    case "$1" in
      arch) printf '%s\\n' {shlex.quote(arch)} ;;
      acpi) return 1 ;;
      *) return 2 ;;
    esac
}}
mock_service() {{
    printf '%s\\n' "$3"
    if [ "$3" = {arg} ]; then return {int(fail)}; fi
}}
"""
    body = prefix.replace("ACPI=/service/acpi", "ACPI=" + arg)
    body = body.replace("minix-service ", "mock_service ")
    result = subprocess.run(["sh"], input=stub + body, text=True,
                            capture_output=True, timeout=5)
    assert not result.stderr, result.stderr
    return result.returncode, result.stdout.splitlines()


with tempfile.TemporaryDirectory() as tmp:
    acpi = Path(tmp) / "acpi"
    acpi.touch(mode=0o755)
    acpi.chmod(0o755)
    assert run("i386", acpi) == (0, [str(acpi), "/service/pci"])
    assert run("i386", Path(tmp) / "missing") == (0, ["/service/pci"])
    assert run("earm", acpi) == (0, [])
    assert run("i386", acpi, True) == (1, [str(acpi)])
    acpi.chmod(0o644)
    assert run("i386", acpi) == (0, ["/service/pci"])

print("ramdisk ACPI/PCI startup order tests passed")
