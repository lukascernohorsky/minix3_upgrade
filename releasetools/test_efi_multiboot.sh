#!/bin/sh
# Exercise the exact EFI assembly after copying it to a new address.
# This is a CPU/ABI test, NOT a boot test with real EFI firmware.
set -eu
export LC_ALL=C
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
mkdir "$tmp/machine"
cat > "$tmp/machine/asm.h" <<'HEADER'
#define _C_LABEL(x) x
#define ENTRY(x) .globl x; x:
HEADER
: > "$tmp/machine/specialreg.h"
${CC:-cc} -m64 -I"$tmp" -c "$root/sys/arch/i386/stand/efiboot/bootx64/multiboot64.S" -o "$tmp/trampoline.o"
readelf -r "$tmp/trampoline.o" | grep -q 'There are no relocations'
cat > "$tmp/probe.ld" <<'LINKER'
SECTIONS {
  . = 0x100000;
  .text : { *(.probe) *(.text) }
  /DISCARD/ : { *(.note*) *(.eh_frame*) }
}
LINKER
for mode in mb1 mb2; do
    if [ "$mode" = mb2 ]; then
        set -- -DTEST_MB2
    else
        set --
    fi
    ${CC:-cc} -m64 "$@" -c "$root/releasetools/efi_multiboot_probe.S" -o "$tmp/probe.o"
    ld -m elf_x86_64 -T "$tmp/probe.ld" --oformat=binary -o "$tmp/$mode.bin" "$tmp/probe.o" "$tmp/trampoline.o"
    if [ "${ASSEMBLE_ONLY:-0}" = 1 ]; then
        echo "$mode: assembled and linked (execution disabled)"
        continue
    fi
    rc=0
    timeout 30 qemu-system-x86_64 -machine pc,accel=tcg -cpu qemu64 -m 64M \
        -display none -serial none -monitor none -no-reboot -no-shutdown \
        -device isa-debug-exit,iobase=0xf4,iosize=0x04 -kernel "$tmp/$mode.bin" \
        || rc=$?
    # isa-debug-exit encodes 0x10 (success) as process exit code 33.
    if [ "$rc" -ne 33 ]; then
        echo "$mode: CPU handoff failed (QEMU exit $rc)" >&2
        exit 1
    fi
    echo "$mode: CPU handoff passed"
done
