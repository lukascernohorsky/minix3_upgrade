"""M11: guest and host evidence for one snapshot-backed NVMe namespace."""
import json
import re
import socket


def guest_probe(nonce):
    if not re.fullmatch(r"uefi[0-9a-f]{8}", nonce):
        raise ValueError("invalid guest nonce")
    # Use the actual prebuilt HDD layout, not guessed NVMe driver names.
    # No /tmp write is accepted as evidence of disk-backed root I/O.
    return (
        'umask 077; command -v sysenv >/dev/null && ! sysenv bootramdisk >/dev/null 2>&1 || exit 1; '
        'mounts=$(mount) || exit 1; '
        'fsdev() { printf "%s\\n" "$mounts" | awk -v p="$1" '
        "'$2==\"on\" && $3==p {n++; if($4==\"type\" && $5==\"mfs\") print $1; else bad=1} "
        "END {if(n!=1 || bad)exit 1}'; }; "
        'root=$(fsdev /) && usr=$(fsdev /usr) && home=$(fsdev /home) || exit 1; '
        'case "$root" in /dev/*p0) ;; *) exit 1;; esac; '
        'test "$usr" = "${root%p0}p1" && test "$home" = "${root%p0}p2" || exit 1; '
        'for dev in "$root" "$usr" "$home"; do test -b "$dev" || exit 1; done; '
        'for m in / /usr /home; do d="${m%/}/' + nonce + '-nvme"; mkdir "$d" || exit 1; '
        'printf %s ' + nonce + ' > "$d/marker" && sync || exit 1; '
        'v=$(cat "$d/marker") && test "$v" = ' + nonce + ' || exit 1; '
        # A read-only raw read forces real device traffic. Never write a
        # block device; all writes are regular files in the COW guest.
        'if test "$m" = /usr; then dd if="$root" of="$d/readback" bs=512 count=128 skip=64 || exit 1; '
        'n=$(wc -c < "$d/readback") && test "$n" -eq 65536 && rm "$d/readback" || exit 1; fi; '
        'rm "$d/marker" && rmdir "$d" || exit 1; done; sync'
    )


def block_counters(entries):
    """Select the named QEMU BlockBackend, never pflash or another disk."""
    if not isinstance(entries, list):
        raise RuntimeError("invalid query-blockstats response")
    matches = [e for e in entries if isinstance(e, dict) and e.get("device") == "nvme-disk"]
    if len(matches) != 1 or not isinstance(matches[0].get("stats"), dict):
        raise RuntimeError("NVMe block backend not uniquely present in QMP stats")
    stats = matches[0]["stats"]
    result = {}
    for key in ("rd_bytes", "wr_bytes"):
        value = stats.get(key)
        if type(value) is not int or value < 0:
            raise RuntimeError("invalid NVMe QMP counter: " + key)
        result[key] = value
    return result


def nvme_block_counters(path):
    try:
        with socket.socket(socket.AF_UNIX) as monitor:
            monitor.settimeout(5)
            monitor.connect(str(path))
            with monitor.makefile("rwb", buffering=0) as stream:
                greeting = json.loads(stream.readline())
                if "QMP" not in greeting:
                    raise RuntimeError("invalid QMP greeting")

                def command(name):
                    stream.write((json.dumps({"execute": name}) + "\n").encode())
                    while True:
                        msg = json.loads(stream.readline())
                        if "error" in msg:
                            raise RuntimeError(str(msg["error"]))
                        if "return" in msg:
                            return msg["return"]

                command("qmp_capabilities")
                return block_counters(command("query-blockstats"))
    except (OSError, ValueError, TypeError) as error:
        raise RuntimeError("cannot read live NVMe QMP counters: " + str(error)) from error


def require_io(before, after):
    """Firmware activity before guest login does not count as guest I/O."""
    delta = {key: after[key] - before[key] for key in ("rd_bytes", "wr_bytes")}
    if any(value <= 0 for value in delta.values()):
        raise RuntimeError("post-login NVMe read/write traffic not proven: " + str(delta))
    return delta
