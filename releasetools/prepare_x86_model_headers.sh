#!/bin/sh
# Prepare an external target include view for an explicit x86 data model.
set -eu
[ "$#" -eq 2 ] || {
    echo "usage: $0 32|64 new-external-include-directory" >&2
    exit 2
}
case "$1" in
    32) arch=i386; minixarch=i386 ;;
    64) arch=amd64; minixarch=x86_64 ;;
    *) echo "invalid x86 header model" >&2; exit 2 ;;
esac
root=$(cd "$(dirname "$0")/.." && pwd -P)
parent=$(cd "$(dirname "$2")" && pwd -P)
inc="$parent/${2##*/}"
case "$inc" in
    "$root"|"$root/"*) echo "choose an include directory outside the source tree" >&2; exit 2 ;;
esac
mkdir "$inc"
mkdir "$inc/machine"
for dir in sys/arch/"$arch"/include minix/include/arch/"$minixarch"/include; do
    for header in "$root/$dir/"*; do
        ln -sf "$header" "$inc/machine/${header##*/}"
    done
done
ln -s "$root/sys/arch/x86/include" "$inc/x86"
profile=legacy; [ "$1" = 32 ] || profile=amd64-56
ln -s "$root/minix/include/minix/ipc_abi/$profile/minix" "$inc/minix"
if [ "$1" = 32 ]; then
    ln -s "$root/sys/arch/i386/include" "$inc/i386"
fi
ln -s "$root/sys/sys/stdint.h" "$inc/stdint.h"
