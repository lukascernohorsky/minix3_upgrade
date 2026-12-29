#!/bin/sh
# Compile the real i386 PM sources with staged i386 headers. Optionally
# exercise their ordinary wait bookkeeping with a host-compatible ELF64
# MINIX header staging; never report this model as native MINIX execution.
set -eu
if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
    echo "usage: $0 I386_STAGED_INCLUDE [ELF64_HOST_MODEL_INCLUDE]" >&2
    exit 2
fi
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
inc32=$(CDPATH= cd -- "$1" && pwd)
cc=${CC:-cc}
readelf=${READELF:-readelf}
work=$(mktemp -d "${TMPDIR:-/tmp}/minix-i386-pm-wait.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM
pm="$root/minix/servers/pm"
compile() {
    bits=$1; inc=$2; shift 2
    "$cc" -m"$bits" -D__NetBSD__ -D__minix -D_MINIX -D_MINIX_SYSTEM=1 \
        -D_SYSTEM=1 -DMINIX_EXPECTED_IPC_PAYLOAD=56 -nostdinc \
        -I"$inc" -isystem "$("$cc" -print-file-name=include)" -I"$pm" -I"$root/minix" \
        -fno-builtin -fno-common -fno-pie -fno-pic -fno-stack-protector \
        -std=gnu99 -Wformat -Werror -O2 -ffunction-sections -fdata-sections "$@"
}
for unit in forkexit signal trace utility; do
    compile 32 "$inc32" -c "$pm/$unit.c" -o "$work/$unit.o"
done
compile 32 "$inc32" -c "$root/releasetools/test_i386_pm_wait.c" -o "$work/test.o"
compile 32 "$inc32" -c "$root/releasetools/test_i386_pm_rusage.c" -o "$work/rusage-test.o"
for obj in "$work"/*.o; do
    details=$(LC_ALL=C "$readelf" -h "$obj")
    printf '%s\n' "$details" | grep -Eq 'Class:[[:space:]]+ELF32'
    printf '%s\n' "$details" | grep -Eq 'Machine:[[:space:]]+Intel 80386'
done
printf '%s\n' 'PASS: six ELF32 i386 PM source/test objects compiled (not executed)'
if [ "$#" -eq 1 ]; then
    printf '%s\n' 'SKIP: optional host wait bookkeeping model (no host headers supplied)'
    exit 0
fi
inc64=$(CDPATH= cd -- "$2" && pwd)
# The host fixture does not inspect boot parameters; the legacy declaration
# requires the exact i386 Multiboot buffer constant when compiling on LP64.
legacy_size=$(awk '$1 == "#define" && $2 == "MULTIBOOT_PARAM_BUF_SIZE" {print $3}' \
    "$inc32/machine/multiboot.h")
case "$legacy_size" in ''|*[!0-9]*) echo 'cannot read legacy buffer constant' >&2; exit 1 ;; esac
for unit in forkexit test; do
    if [ "$unit" = test ]; then src="$root/releasetools/test_i386_pm_wait.c"; else src="$pm/$unit.c"; fi
    compile 64 "$inc64" -DMULTIBOOT_PARAM_BUF_SIZE="$legacy_size" \
        -c "$src" -o "$work/host-$unit.o"
done
# This deliberately links only retained bookkeeping functions, not a PM
# executable or its kernel/VM/VFS dependencies. The fixture rejects IPC.
"$cc" -m64 -no-pie -Wl,--gc-sections "$work/host-test.o" "$work/host-forkexit.o" \
    -o "$work/host-model"
compile 64 "$inc64" -DMULTIBOOT_PARAM_BUF_SIZE="$legacy_size" -c "$pm/utility.c" -o "$work/host-utility.o"
compile 64 "$inc64" -DMULTIBOOT_PARAM_BUF_SIZE="$legacy_size" -c "$root/releasetools/test_i386_pm_rusage.c" -o "$work/host-rusage-test.o"
"$cc" -m64 -no-pie -Wl,--gc-sections "$work/host-rusage-test.o" "$work/host-utility.o" -o "$work/host-rusage-model"
"$work/host-rusage-model"
"$work/host-model"
printf '%s\n' 'PASS: LP64 host bookkeeping model only; native i386 PM execution remains untested'
