#!/usr/bin/env bash
# Real isolated VirtIO-FS qualification. No host files outside the fixture are exported.
set -euo pipefail
test "$#" -eq 4 || { echo "usage: $0 RAW_IMAGE OVMF_CODE OVMF_VARS LOGDIR" >&2; exit 2; }
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
image=$(realpath -- "$1")
code=$(realpath -- "$2")
template=$(realpath -- "$3")
mkdir -p "$4"
out=$(realpath -- "$4")
test -f "$image" && test -f "$code" && test -f "$template"
sha256sum -- "$image" > "$out/fs-boot-sha256"
work=$(mktemp -d "${TMPDIR:-/tmp}/virtiofs.XXXXXX")
vars="$work/vars.fd"
view="$work/readonly"
sock="$work/fs.sock"
daemon=
cleanup() {
  rc=$?
  trap - EXIT
  if [ -n "$daemon" ]; then
    kill "$daemon" 2>/dev/null || :
    wait "$daemon" || :
  fi
  if mountpoint -q "$view"; then
    sudo umount "$view" || { echo "Private read-only unmount failed" >&2; exit 1; }
  fi
  rm -rf -- "$work"
  exit "$rc"
}
trap cleanup EXIT
python3 -B "$root/releasetools/qa_virtio_fs.py" create "$work/export"
mkdir -m 700 "$view"
# An independently read-only host mount; retain the daemon namespace sandbox.
sudo mount --bind "$work/export" "$view"
sudo mount -o remount,bind,ro "$view"
findmnt --mountpoint "$view" -n -o OPTIONS | tr , '\n' | grep -Fx ro
python3 -B "$root/releasetools/qa_virtio_fs.py" verify "$view"
binary=/usr/lib/qemu/virtiofsd
test -x "$binary"
"$binary" --version | tee "$out/virtiofsd-version.log"
sudo --non-interactive timeout --kill-after=5s 20m "$binary" \
  --sandbox namespace --log-level debug --socket-path "$sock" --shared-dir "$view" \
  >"$out/virtiofsd.log" 2>&1 &
daemon=$!
for i in $(seq 1 100); do
  test ! -L "$sock"
  if [ -S "$sock" ]; then break; fi
  kill -0 "$daemon"
  sleep 0.1
done
test -S "$sock"
sudo chown "$(id -u):$(id -g)" "$sock"
chmod 600 "$sock"
cp "$template" "$vars"
rc=0
python3 -B "$root/releasetools/test_minix_uefi.py" --virtio --virtio-modern --virtio-fs "$sock" \
  "$image" "$code" "$vars" "$out" || rc=$?
# Verify host export and raw boot image even after a guest failure.
python3 -B "$root/releasetools/qa_virtio_fs.py" verify "$work/export"
findmnt --mountpoint "$view" -n -o OPTIONS | tr , '\n' | grep -Fx ro
sha256sum --strict -c "$out/fs-boot-sha256"
test "$rc" -eq 0
python3 - "$out/uefi-boot-status.json" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    result = json.load(f)
if (result.get("login") is not True or
    result.get("virtio_fs") != "two private VirtIO-FS read-only mount/offset/EOF/directory/independent-open/unmount cycles" or
    result.get("virtio_transport") != "modern-only PCI; requested device checks passed"):
    raise SystemExit("Missing completed guest VirtIO-FS qualification")
PY
