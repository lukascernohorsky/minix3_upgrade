#!/bin/sh
# Compile/link all real service objects using target i386 headers. This
# also checks the same class metadata core as ELF64. Both checks stop
# at relocatable objects, before native executables or hardware execution.
set -eu
set -f
export LC_ALL=C
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
driver=minix/drivers/usb/usb2hcd

# Use the literal Makefile source manifest, including continuations.
sources=$(awk '
    /^SRCS[[:space:]]*=/ {
        sub(/^SRCS[[:space:]]*=[[:space:]]*/, "")
        active = 1
    }
    active {
        more = sub(/[[:space:]]*\\[[:space:]]*$/, "")
        print
        if (!more) exit
    }
' "$driver/Makefile")
test -n "$sources"
listed=$(printf '%s\n' $sources | sort)
set +f
actual=$(for file in "$driver/"*.c; do printf '%s\n' "${file##*/}"; done | sort)
if [ "$listed" != "$actual" ]; then
    echo "USB2 Makefile SRCS does not match the production C files" >&2
    exit 1
fi

mkdir "$tmp/machine"
for dir in sys/arch/i386/include minix/include/arch/i386/include; do
    for header in "$PWD/$dir/"*; do
        ln -sf "$header" "$tmp/machine/${header##*/}"
    done
done
ln -s "$PWD/sys/arch/i386/include" "$tmp/i386"
ln -s "$PWD/sys/arch/x86/include" "$tmp/x86"
ln -s "$PWD/minix/include/minix/ipc_abi/legacy/minix" "$tmp/minix"
ln -s "$PWD/sys/sys/stdint.h" "$tmp/stdint.h"

# Independently compile the optional offline CLI with the selected
# target headers, and link only the existing metadata implementation.
compile_offline_report()
{
    label=$1
    bits=$2
    ld_machine=$3
    report=$4
    shift 4
    "${CC:-cc}" "-m$bits" -O2 -std=gnu99 -fno-pie -fno-builtin         -ffreestanding -c "$@" -I"$driver"         -Wall -Wextra -Wformat=2 -Wstrict-prototypes -Werror         releasetools/usb2-$report-report/report.c -o "$tmp/$label-$report-report.o"
    "${LD:-ld}" -m "$ld_machine" -r "$tmp/$label-$report-report.o"         "$tmp/$label/configuration_descriptor.o" -o "$tmp/$label-$report-linked.o"
    "${READELF:-readelf}" -h "$tmp/$label-$report-linked.o" |
        grep -Eq "Class:[[:space:]]+ELF$bits"
    "${NM:-nm}" -g --defined-only "$tmp/$label-$report-linked.o" |
        grep -Eq '[[:space:]]T[[:space:]]+main$'
    if "${NM:-nm}" -u "$tmp/$label-$report-linked.o" | grep -Eq '[[:space:]]usb2_'; then
        echo "Unresolved internal USB2 $report report reference ($label)" >&2
        exit 1
    fi
    echo "USB2 offline $report report ELF$bits object link passed ($label)"
}


compile_audio_report()
{
    label=$1
    bits=$2
    ld_machine=$3
    shift 3
    compile_offline_report "$label" "$bits" "$ld_machine" audio "$@"
    compile_offline_report "$label" "$bits" "$ld_machine" camera "$@"
    compile_offline_report "$label" "$bits" "$ld_machine" power "$@"
}

declared=$(grep -Eo 'usb2_[[:alnum:]_]+[[:space:]]*\(' "$driver/usb2.h" |
    sed 's/[[:space:]]*($//' | sort -u)
test -n "$declared"
for mode in up smp; do
    mkdir "$tmp/$mode"
    set --
    if [ "$mode" = smp ]; then
        set -- -DCONFIG_SMP -DCONFIG_MAX_CPUS=8
    fi
    for source in $sources; do
        "${CC:-cc}" -m32 -O2 -std=gnu99 -fno-pie -fno-builtin \
            -ffreestanding -c \
            -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 "$@" \
            -I"$tmp" -Iminix/include -Iinclude -Isys -Iminix -Ilib/libpci \
            -Wall -Wstrict-prototypes -Wmissing-prototypes -Wpointer-arith \
            -Wreturn-type -Wswitch -Wshadow -Wcast-qual -Wwrite-strings \
            -Wextra -Wno-unused-parameter -Wno-sign-compare -Wno-pointer-sign \
            -Wno-unused -Werror "$driver/$source" \
            -o "$tmp/$mode/${source%.c}.o"
    done
    "${LD:-ld}" -m elf_i386 -r "$tmp/$mode/"*.o -o "$tmp/$mode-USB2.o"
    "${READELF:-readelf}" -h "$tmp/$mode-USB2.o" | grep -Eq 'Class:[[:space:]]+ELF32'
    "${READELF:-readelf}" -h "$tmp/$mode-USB2.o" | grep -Eq 'Machine:[[:space:]]+Intel 80386'
    defined=$("${NM:-nm}" -g --defined-only "$tmp/$mode-USB2.o" |
        awk '$2=="T" && $3 ~ /^usb2_/ { print $3 }' | sort -u)
    if [ "$declared" != "$defined" ]; then
        echo "USB2 public symbol declarations/definitions disagree ($mode)" >&2
        exit 1
    fi
    if "${NM:-nm}" -u "$tmp/$mode-USB2.o" | grep -Eq '[[:space:]]usb2_'; then
        echo "USB2 unresolved internal reference ($mode)" >&2
        exit 1
    fi
    echo "Production USB2 i386 $mode ELF32 object link and public interface passed"
    compile_audio_report "$mode" 32 elf_i386         -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 "$@"         -I"$tmp" -Iminix/include -Iinclude -Isys -Iminix
done

# Independently verify the same architecture-neutral class metadata sources
# in ELF32 and ELF64. Do not compile the x86 controller/bus/SEF adapter as
# amd64 just because the pure metadata core can build for both data models.
core_sources='device_descriptor.c configuration_descriptor.c hid_boot.c
mass_storage.c hub_metadata.c string_descriptor.c cdc_line_coding.c cdc_serial_state.c cdc_network_state.c'

core_symbols()
{
    "${NM:-nm}" -g --defined-only "$1" |
        awk '$2=="T" && $3 ~ /^usb2_/ { print $3 }' | sort -u
}

for mode in up smp; do
    set --
    for source in $core_sources; do
        set -- "$@" "$tmp/$mode/${source%.c}.o"
    done
    "${LD:-ld}" -m elf_i386 -r "$@" -o "$tmp/$mode-core32.o"
    if "${NM:-nm}" -u "$tmp/$mode-core32.o" | grep -Eq '[[:space:]]usb2_'; then
        echo "Unresolved internal USB2 class reference ($mode ELF32)" >&2
        exit 1
    fi
done
expected=$(core_symbols "$tmp/up-core32.o")
test -n "$expected"
test "$expected" = "$(core_symbols "$tmp/smp-core32.o")"

# The default ELF64 check uses host headers, not an amd64 MINIX release.
# If an independently checked-out amd64 port is available, explicitly
# point the test at its real target headers for an additional check.
compile_core64()
{
    label=$1
    shift
    mkdir "$tmp/$label"
    for source in $core_sources; do
        "${CC:-cc}" -m64 -O2 -std=gnu99 -fno-pie -fno-builtin \
            -ffreestanding -c "$@" \
            -Wall -Wstrict-prototypes -Wmissing-prototypes -Wpointer-arith \
            -Wreturn-type -Wswitch -Wshadow -Wcast-qual -Wwrite-strings \
            -Wextra -Werror "$driver/$source" \
            -o "$tmp/$label/${source%.c}.o"
    done
    "${LD:-ld}" -m elf_x86_64 -r "$tmp/$label/"*.o -o "$tmp/$label-core64.o"
    "${READELF:-readelf}" -h "$tmp/$label-core64.o" | grep -Eq 'Class:[[:space:]]+ELF64'
    "${READELF:-readelf}" -h "$tmp/$label-core64.o" | grep -Eq 'Machine:[[:space:]]+Advanced Micro Devices X86-64'
    test "$expected" = "$(core_symbols "$tmp/$label-core64.o")"
    if "${NM:-nm}" -u "$tmp/$label-core64.o" | grep -Eq '[[:space:]]usb2_'; then
        echo "Unresolved internal USB2 class reference ($label ELF64)" >&2
        exit 1
    fi
    echo "Production USB2 class core ELF32/ELF64 symbol/link comparison passed ($label)"
    compile_audio_report "$label" 64 elf_x86_64 "$@"
}

compile_core64 host
if [ -n "${USB2_AMD64_HEADER_ROOT:-}" ]; then
    root=$(CDPATH= cd -- "$USB2_AMD64_HEADER_ROOT" && pwd)
    test -d "$root/sys/arch/amd64/include"
    test -f "$root/sys/sys/stdint.h"
    mkdir "$tmp/amd64-headers"
    ln -s "$root/sys/arch/amd64/include" "$tmp/amd64-headers/machine"
    ln -s "$root/sys/arch/amd64/include" "$tmp/amd64-headers/amd64"
    ln -s "$root/sys/arch/x86/include" "$tmp/amd64-headers/x86"
    ln -s "$root/sys/sys/stdint.h" "$tmp/amd64-headers/stdint.h"
    for mode in up smp; do
        set --
        if [ "$mode" = smp ]; then
            set -- -DCONFIG_SMP -DCONFIG_MAX_CPUS=8
        fi
        compile_core64 "target-$mode" \
            -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 "$@" \
            -I"$tmp/amd64-headers" -I"$root/minix/include" -I"$root/include" \
            -I"$root/sys" -I"$root/minix"
    done
fi
