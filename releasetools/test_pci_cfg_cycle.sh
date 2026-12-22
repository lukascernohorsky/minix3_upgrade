#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
pci=minix/drivers/bus/pci
cc -std=c99 -Wall -Wextra -Werror -I"$pci" "$pci/cfg_cycle.c" \
    releasetools/test_pci_cfg_cycle.c -o "$tmp/cfg-cycle"
"$tmp/cfg-cycle"
python3 releasetools/test_pci_cfg_ipc.py
python3 releasetools/test_pci_bar_probe.py
