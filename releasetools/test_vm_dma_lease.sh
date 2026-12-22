#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
vm=minix/servers/vm
cc -std=c99 -Wall -Wextra -Werror -I"$vm" "$vm/dma_lease.c" \
    releasetools/test_vm_dma_lease.c -o "$tmp/dma-lease"
"$tmp/dma-lease"
