"""Validate one isolated rsprobe serial transcript after guest cleanup."""
import re
import sys
from pathlib import Path


def check(log):
    events = []
    for line in log.splitlines():
        match = re.fullmatch(r"MINIX_RSPROBE (fresh|restarted) ep=(-?\d+)", line.strip())
        if match:
            events.append(match[1])
        elif line.strip() in ("RS_PROBE_BEGIN", "RS_PROBE_DOWN_OK"):
            events.append(line.strip())
    if events != ["RS_PROBE_BEGIN", "fresh", "restarted", "RS_PROBE_DOWN_OK"]:
        raise ValueError(f"unexpected RS lifecycle: {events}")


if __name__ == "__main__":
    check(Path(sys.argv[1]).read_text(errors="replace"))
    print("RS restart and cleanup markers verified")
