#!/bin/sh
# Compile/link all real service objects using target i386 headers. This
# deliberately stops at an ELF32 relocatable object, before a native
# MINIX executable/link or any hardware/guest execution.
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
ln -s "$PWD/sys/sys/stdint.h" "$tmp/stdint.h"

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
done
