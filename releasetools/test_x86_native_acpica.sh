#!/bin/sh
# Build the full existing ACPICA driver object inventory, without running it.
# Only the pure native integer helpers are executed in the host-model lane.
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
driver="$root/minix/drivers/power/acpi"
if [ "$native_archive" = yes ]; then label='actual MINIX Clang'; active_cc=clang; else label='host-model GCC'; active_cc=gcc; fi
cat > "$work/width.c" <<'C'
#include "acpi.h"
#include <stdint.h>
#ifndef __ACMINIX_H__
#error MINIX target header not selected
#endif
_Static_assert(ACPI_MACHINE_WIDTH == sizeof(void *)*8, "ACPICA native machine width");
_Static_assert(sizeof(ACPI_SIZE)==sizeof(void *), "ACPICA size must match pointer");
_Static_assert(sizeof(ACPI_NATIVE_INT)==sizeof(void *), "ACPICA native integer width");
_Static_assert(sizeof(ACPI_PHYSICAL_ADDRESS)==sizeof(void *), "ACPICA physical address width");
_Static_assert(sizeof(UINT32)==4 && sizeof(UINT64)==8,"ACPICA fixed types");
_Static_assert(sizeof(ACPI_TABLE_HEADER)==36, "ACPI firmware header layout");
#if defined(__x86_64__)
#ifndef ACPI_USE_NATIVE_DIVIDE
#error AMD64 native division required
#endif
#ifdef ACPI_DIV_64_BY_32
#error AMD64 must not use legacy assembly helpers
#endif
#else
#ifdef ACPI_USE_NATIVE_DIVIDE
#error i386 division policy must remain unchanged
#endif
#ifndef ACPI_DIV_64_BY_32
#error i386 legacy division helper required
#endif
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
    baseflags="-nostdinc -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 -I$inc -isystem $builtin -I$root/minix -I$driver/include"
    # The imported ACPICA diagnostic no-op inline functions have unused named parameters.
    x86_archive_compile $baseflags -DACPI_LIBRARY -ffreestanding -std=gnu99 \
        -Wall -Wextra -Werror -Wno-unused-parameter -fsyntax-only "$work/width.c"
    # Match the hosted GCC runcom environment, including fixed-field diagnostics.
    host_fortify=
    if [ "$native_archive" = no ]; then
        host_fortify='-D_FORTIFY_SOURCE=2'
    fi
    obj="$work/ELF$bits"; mkdir "$obj"
    acpi_make() {
        MAKEOBJDIR="$obj" MAKESYSPATH="$root/share/mk" CPPFLAGS="$baseflags $host_fortify" \
            CFLAGS="-ffreestanding -fno-builtin -fno-pie -fno-pic -fno-stack-protector -std=gnu99 -O2 -Wall -Wextra -Wmissing-field-initializers -Wno-unused-parameter" \
            "$nbmake" -m "$root/share/mk" -C "$driver" MACHINE="$machine" MACHINE_ARCH="$arch" NETBSDSRCDIR="$root" \
            _SRC_TOP_OBJ_="$obj" MAKECONF=/dev/null USETOOLS=no MKUNPRIVED=yes CC="$model_cc $model_flags" ACTIVE_CC="$active_cc" "$@"
    }
    sources=$(acpi_make -V '${SRCS}')
    set -- $sources
    test "$#" -eq 151
    objects=
    for src do
        case "$src" in *[!a-zA-Z0-9_.]*|*.c.c) exit 1;; *.c) ;; *) exit 1;; esac
        objects="$objects ${src%.c}.o"
    done
    acpi_make $objects > "$work/build.log" 2>&1 || { cat "$work/build.log"; exit 1; }
    x86_archive_check_compiles "$work/build.log" 151
    set -- "$obj"/*.o; test "$#" -eq 151
    for each do
        "${READELF:-readelf}" -h "$each" > "$work/elf"
        grep -Eq "Class:[[:space:]]+ELF$bits" "$work/elf"
        grep -Eq "Machine:[[:space:]]+$machdesc" "$work/elf"
        grep -Eq 'Type:[[:space:]]+REL' "$work/elf"
    done
    if [ "$native_archive" = yes ]; then selected_emulation=$emulation
    elif [ "$bits" = 32 ]; then selected_emulation=elf_i386
    else selected_emulation=elf_x86_64; fi
    "$target_ld" -m "$selected_emulation" -r "$@" -o "$obj/combined.rel"
    "${NM:-nm}" -g -P --defined-only "$obj/combined.rel" > "$work/symbols"
    for sym in main AcpiInitializeSubsystem AcpiInitializeTables AcpiOsInitialize AcpiUtDivide; do
        awk -v sym="$sym" '$1==sym && $2=="T" {n++} END{exit n!=1}' "$work/symbols"
    done
    echo "PASS: $label ELF$bits IPC$MINIX_IPC_PAYLOAD actual 151 ACPICA objects, native widths and combined relocatable (no device activation)"
    if [ "$bits" = 64 ] && [ -n "${X86_ACPICA_LINK_EXPORT_DIR:-}" ]; then
        test -d "$X86_ACPICA_LINK_EXPORT_DIR"
        test ! -e "$X86_ACPICA_LINK_EXPORT_DIR/acpica.rel"
        cp "$obj/combined.rel" "$X86_ACPICA_LINK_EXPORT_DIR/acpica.rel"
    fi
    # A host-model object is not a native service executable. Only the pure
    # arithmetic translation unit is run with a local ordinary-value fixture.
    if [ "$bits" = 64 ] && [ "$native_archive" = no ]; then
        cat > "$work/math.c" <<'C'
#include "acpi.h"
#include "accommon.h"
static unsigned errors;
void AcpiError(const char *module, UINT32 line, const char *format, ...)
{ (void)module; (void)line; (void)format; ++errors; }
int main(void)
{
    const UINT64 vals[] = {0, 1, 0xffffffffULL, 0x100000000ULL,
        0x123456789abcdef0ULL, 0xffffffffffffffffULL};
    unsigned i,j;
    UINT64 q,r;
    UINT32 rs;
    for (i=0;i<sizeof(vals)/sizeof(vals[0]);++i) {
        for (j=1;j<sizeof(vals)/sizeof(vals[0]);++j) {
            if (AcpiUtDivide(vals[i],vals[j],&q,&r)!=AE_OK ||
                q!=vals[i]/vals[j] || r!=vals[i]%vals[j]) return 1;
        }
        for(j=1;j<4;++j) {
            UINT32 d=(UINT32)vals[j];
            if (!d) continue;
            if(AcpiUtShortDivide(vals[i],d,&q,&rs)!=AE_OK ||
                q!=vals[i]/d || rs!=vals[i]%d) return 2;
        }
        if(AcpiUtDivide(vals[i],1,0,0)!=AE_OK) return 3;
    }
    return errors!=0;
}
C
        x86_archive_compile $baseflags -DACPI_LIBRARY -std=gnu99 -ffreestanding -Wall -Wextra -Werror \
            -Wno-unused-parameter -c "$work/math.c" -o "$work/math.o"
        "${CC:-cc}" -m64 -no-pie "$work/math.o" "$obj/utmath.o" -o "$work/math"
        "$work/math"
        echo 'PASS: host-model GCC ELF64 actual ACPICA native integer arithmetic (no service execution)'
        x86_archive_compile $baseflags -DACPI_LIBRARY -D_FORTIFY_SOURCE=2 -ffreestanding -fno-builtin -O2 \
            -std=gnu99 -Wall -Wextra -Werror -Wno-unused-parameter \
            -ffunction-sections -fdata-sections -I"$driver" \
            -c releasetools/test_acpica_fixed_ids.c -o "$work/fixed-ids.o"
        "${CC:-cc}" -m64 -no-pie -Wl,--gc-sections "$work/fixed-ids.o" -o "$work/fixed-ids"
        "$work/fixed-ids"
        echo 'PASS: actual ACPICA fixed IDs, 18 ordinary padding/truncation cases (no firmware access)'
    fi
done
