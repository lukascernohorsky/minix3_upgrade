#!/bin/sh
# Compile the actual AHCI hardware service from installed architecture headers.
# No target execution, MMIO, IRQ activation or real DMA. A driver link and
# runtime installation path remain separately qualified.
set -eu
[ "$#" -eq 2 ] || { echo "usage: $0 NBMAKE STAGED_HEADERS" >&2; exit 2; }
nbmake=$(command -v "$1")
case "$nbmake" in /*) ;; *) nbmake="$PWD/$nbmake";; esac
headers=$(cd "$2" && pwd -P)
cd "$(dirname "$0")/.."; root=$PWD
. "$root/releasetools/x86-native-archive-tools.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
export LC_ALL=C
x86_archive_mode
x86_archive_check_input "$headers"
requested=${X86_IPC_PAYLOAD-56}
case "$requested" in 56|120) ;; *) echo "Invalid AHCI SDK payload" >&2; exit 2;; esac
if ! grep -Fxq "#define MINIX_IPC_CONFIG_PAYLOAD_BYTES 56" "$headers/ELF32/minix/ipc_abi_config.h" ||
   ! grep -Fxq "#define MINIX_IPC_CONFIG_PAYLOAD_BYTES $requested" "$headers/ELF64/minix/ipc_abi_config.h"; then
    echo "AHCI SDK IPC profiles disagree with requested qualification" >&2; exit 2
fi
if [ "$native_archive" = yes ]; then label='actual MINIX Clang'; active_cc=clang; else label='host-model GCC'; active_cc=gcc; fi
cat > "$work/client.c" <<'C'
#include <stdint.h>
#include <machine/pci.h>
#include <machine/interrupt.h>
_Static_assert(PCI_CR == 4 && PCI_CR_MAST_EN == 4 && PCI_CR_MEM_EN == 2, "PCI command");
_Static_assert(PCI_BAR_6 == 0x24 && PCI_T3_AHCI == 0x010601, "AHCI PCI registers");
_Static_assert(CLOCK_IRQ == 0 && RS232_IRQ == 4 && AT_WINI_1_IRQ == 15, "ISA IRQ numbers");
#if defined(__i386__)
_Static_assert(KERN_CALL_VECTOR_ORIG == 32 && IPC_VECTOR_ORIG == 33, "legacy gate");
_Static_assert(VECTOR(0) == 0x50 && VECTOR(15) == 0x77, "legacy IRQ vector");
# if defined(USE_APIC)
_Static_assert(NR_IRQ_VECTORS == 64, "legacy APIC capacity");
# else
_Static_assert(NR_IRQ_VECTORS == 16, "legacy PIC capacity");
# endif
#elif defined(__x86_64__)
# if defined(KERN_CALL_VECTOR_ORIG) || defined(IPC_VECTOR_ORIG) || defined(VECTOR)
#  error Native AMD64 must not acquire i386 interrupt gates
# endif
_Static_assert(NR_IRQ_VECTORS == 16, "current AMD64 IRQ capacity");
#else
# error x86 target required
#endif
C
for bits in 32 64; do
    case "$bits" in
      32) machine=i386; arch=i386; machdesc='Intel 80386';;
      64) machine=amd64; arch=x86_64; machdesc='Advanced Micro Devices X86-64';;
    esac
    x86_archive_model
    inc="$headers/ELF$bits"
    grep -Fxq "#define MINIX_IPC_CONFIG_PAYLOAD_BYTES $MINIX_IPC_PAYLOAD" "$inc/minix/ipc_abi_config.h"
    cmp "$inc/minix/pci_regs.h" "$root/minix/include/minix/pci_regs.h"
    cmp "$inc/x86/minix_interrupt.h" "$root/sys/arch/x86/include/minix_interrupt.h"
    for h in pci.h interrupt.h; do
        cmp "$inc/machine/$h" "$root/minix/include/arch/$arch/include/$h"
    done
    for extra in '' -DUSE_APIC; do
        x86_archive_compile -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 $extra \
            -nostdinc "-I$inc" -isystem "$builtin" -ffreestanding -std=gnu99 \
            -Wall -Wextra -Werror -fsyntax-only "$work/client.c"
    done
    for mode in UP SMP; do
        obj="$work/$bits-$mode"
        mkdir "$obj"
        flags=
        [ "$mode" != SMP ] || flags='-DCONFIG_SMP -DCONFIG_MAX_CPUS=8'
        # Use the normal driver Makefile's actual ahci.o recipe; no synthetic
        # C stand-in, alternate source list, or fake MMIO/IRQ providers.
        MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" \
            CPPFLAGS="-nostdinc -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -I$inc -isystem $builtin -I$root/minix $flags" \
            CFLAGS="-ffreestanding -fno-builtin -fno-pie -fno-pic -fno-stack-protector -std=gnu99 -Wall -Wextra -Werror -Wformat=2 -O2" \
            "$nbmake" -m "$root/share/mk" -C "$root/minix/drivers/storage/ahci" \
            MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" MAKECONF=/dev/null USETOOLS=no MKUNPRIVED=yes \
            CC="$model_cc $model_flags" ACTIVE_CC="$active_cc" ahci.o \
            > "$work/compile.log" 2>&1 || { cat "$work/compile.log"; exit 1; }
        x86_archive_check_compiles "$work/compile.log" 1
        "${READELF:-readelf}" -h "$obj/ahci.o" > "$work/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
        grep -Eq "Machine:[[:space:]]+$machdesc" "$work/elf"
        grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
        "${NM:-nm}" -u -P "$obj/ahci.o" > "$work/imports"
        for sym in pci_get_bar vm_map_phys sys_irqctl; do
            awk -v sym="$sym" '$1==sym && $2=="U"{ok=1} END{exit !ok}' "$work/imports"
        done
        echo "PASS: $label ELF$bits IPC$MINIX_IPC_PAYLOAD $mode actual production AHCI object and shared PCI/IRQ headers (no device activation)"
    done
done
