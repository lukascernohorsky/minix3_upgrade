#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
ata=minix/drivers/storage/at_wini
cc -std=c99 -Wall -Wextra -Werror -I"$ata" "$ata/dma_prdt.c" \
    releasetools/test_at_dma_prdt.c -o "$tmp/ata"
"$tmp/ata"
python3 releasetools/test_at_dma_setup.py
python3 releasetools/test_at_dma_wait.py
