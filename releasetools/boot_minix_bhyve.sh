#!/bin/sh
# FreeBSD-only interactive test. Boot a copy, never the source image.
set -eu
[ "$#" -ge 2 ] && [ "$#" -le 4 ] || {
    echo "usage: $0 RAW_HDD_IMAGE BHYVE_UEFI.fd [1|2|4|8] [virtio-blk|ahci-hd]" >&2
    exit 2
}
[ "$(uname -s)" = FreeBSD ] || { echo "FreeBSD required" >&2; exit 1; }
image=$1 firmware=$2 cpus=${3:-1} transport=${4:-virtio-blk}
case "$cpus" in 1|2|4|8) ;; *) exit 2 ;; esac
case "$transport" in virtio-blk|ahci-hd) ;; *) exit 2 ;; esac
[ -f "$image" ] && [ ! -L "$image" ] && [ -f "$firmware" ] || exit 1
[ "$(id -u)" = 0 ] || { echo "Run as root, with vmm loaded." >&2; exit 1; }
work=$(mktemp -d /tmp/minix-bhyve.XXXXXX)
vm=minix-qa-${work##*.}
trap 'bhyvectl --destroy --vm="$vm" >/dev/null 2>&1 || :; rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cp "$image" "$work/disk.img"
echo "Disposable $transport boot: $vm ($cpus vCPU). Test with id -u, uname -a, date, sysctl -n hw.ncpuonline."
bhyve -c "$cpus" -m 2G -H -P -A -s 0,hostbridge \
    -s "3,$transport,$work/disk.img" -s 31,lpc -l com1,stdio \
    -l "bootrom,$firmware" "$vm"
