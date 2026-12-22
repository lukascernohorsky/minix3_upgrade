#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
pci=minix/drivers/bus/pci
cc -std=c99 -Wall -Wextra -Werror -I"$pci" "$pci/dma_fence.c" \
    releasetools/test_pci_dma_fence.c -o "$tmp/dma-fence"
"$tmp/dma-fence"
