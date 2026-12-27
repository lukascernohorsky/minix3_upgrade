#!/bin/sh
# Actual ACPICA PCI routing reader, with only firmware and MINIX OS boundaries
# mocked. Verify real i386 driver objects separately; no hardware access.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
core=minix/drivers/power/acpi
case "${ACPI_PRT_SANITIZE:-0}" in
    0) set -- ;;
    1) set -- -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer -no-pie ;;
    *) echo 'ACPI_PRT_SANITIZE must be 0 or 1' >&2; exit 2 ;;
esac
"${CC:-cc}" -std=c99 -O2 -Wall -Wextra -Werror -pedantic "$@" \
    -I"$core" "$core/pci_prt.c" releasetools/test_acpi_pci_prt_core.c \
    -o "$work/core"
"$work/core"

mkdir -p "$work/shim/minix"
cat > "$work/shim/minix/driver.h" <<'DRIVER'
#ifndef TEST_MINIX_DRIVER_H
#define TEST_MINIX_DRIVER_H
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define EXTERN extern
#define OK 0
struct machine { int apic_enabled; };
#endif
DRIVER
cat > "$work/shim/minix/ipc.h" <<'IPC'
#ifndef TEST_MINIX_IPC_H
#define TEST_MINIX_IPC_H
#include <stdint.h>
typedef int32_t endpoint_t;
typedef int32_t i32_t;
typedef uint32_t u32_t;
typedef uint8_t u8_t;
typedef struct { uint32_t words[16]; } message;
#endif
IPC

# The source is compiled directly, using actual ACPICA host public headers
# and actual MINIX ACPI IPC structs. Only the OS/firmware boundaries above
# are supplied by fixture code.
"${CC:-cc}" -std=c99 -O2 -Wall -Wextra -Werror -Wno-unused-parameter \
    -fno-strict-aliasing "$@" -I"$work/shim" -I"$core" -Iminix/include \
    -I"$core/include" "$core/pci_prt.c" releasetools/test_acpi_pci_prt_driver.c \
    -o "$work/driver"
"$work/driver"

# Confirm the production service selects both driver sources. Native
# target objects use the genuine MINIX ACPICA platform header instead
# of the Linux host's platform configuration.
test "$(grep -c '^[[:space:]]*pci\.c[[:space:]]*\\$' "$core/Makefile")" -eq 1
test "$(grep -c '^[[:space:]]*pci_prt\.c[[:space:]]*\\$' "$core/Makefile")" -eq 1
mkdir "$work/machine"
for dir in sys/arch/i386/include minix/include/arch/i386/include; do
    for header in "$PWD/$dir/"*; do
        ln -sf "$header" "$work/machine/${header##*/}"
    done
done
ln -s "$PWD/sys/arch/i386/include" "$work/i386"
ln -s "$PWD/sys/arch/x86/include" "$work/x86"
ln -s "$PWD/sys/sys/stdint.h" "$work/stdint.h"
cat > "$work/model.c" <<'MODEL'
#include <acpi.h>
_Static_assert(ACPI_MACHINE_WIDTH == 32 && sizeof(void *) == 4,
    "native i386 ACPICA data model");
MODEL
for mode in up smp; do
    set --
    [ "$mode" != smp ] || set -- -DCONFIG_SMP -DCONFIG_MAX_CPUS=8
    for src in "$core/pci.c" "$core/pci_prt.c" "$work/model.c"; do
        object="$work/$mode-${src##*/}.o"
        "${CC:-cc}" -m32 -std=c99 -O2 -fno-builtin -ffreestanding \
            -U__linux__ -Ulinux -U_LINUX \
            -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -DACPI_LIBRARY "$@" \
            -I"$work" -Iminix/include/minix/ipc_abi/legacy -Iminix/include -Iinclude -Isys -Iminix -I"$core/include" \
            -Wall -Wstrict-prototypes -Wmissing-prototypes -Wpointer-arith \
            -Wreturn-type -Wswitch -Wshadow -Wcast-qual -Wwrite-strings \
            -Wextra -Wno-unused-parameter -Wno-sign-compare -Wno-pointer-sign \
            -Wno-unused -Werror -c "$src" -o "$object"
        LC_ALL=C "${READELF:-readelf}" -h "$object" > "$work/header"
        grep -Eq 'Class:[[:space:]]+ELF32' "$work/header"
        grep -Eq 'Machine:[[:space:]]+Intel 80386' "$work/header"
    done
    "${LD:-ld}" -m elf_i386 -r "$work/$mode-pci.c.o" \
        "$work/$mode-pci_prt.c.o" -o "$work/$mode-linked.o"
    LC_ALL=C "${READELF:-readelf}" -h "$work/$mode-linked.o" > "$work/header"
    grep -Eq 'Class:[[:space:]]+ELF32' "$work/header"
    grep -Eq 'Machine:[[:space:]]+Intel 80386' "$work/header"
    LC_ALL=C "${NM:-nm}" -u "$work/$mode-linked.o" > "$work/imports"
    if grep -Eq 'pci_prt_' "$work/imports"; then
        echo 'Unresolved ACPI PRT helper after object link' >&2
        exit 1
    fi
    LC_ALL=C "${NM:-nm}" "$work/$mode-linked.o" > "$work/symbols"
    for symbol in do_get_irq do_map_bridge pci_scan_devices pci_prt_next pci_prt_validate pci_prt_table_record; do
        grep -Eq "[[:space:]]T[[:space:]]+$symbol$" "$work/symbols"
    done
    echo "PASS: actual ACPI PCI routing objects and partial i386 $mode ELF32 link"
done
