#!/bin/sh
# Native host model and real i386 production-header service object checks.
# Does not touch host/guest input devices, ports or interrupts.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
core=minix/drivers/hid/pckbd
case "${PCKBD_UBSAN:-0}" in
    0) set -- ;;
    1) set -- -fsanitize=undefined -fno-sanitize-recover=all ;;
    *) echo 'PCKBD_UBSAN must be 0 or 1' >&2; exit 2 ;;
esac
"${CC:-cc}" -std=c99 -O2 -Wall -Wextra -Werror -pedantic "$@" \
    -I"$core" "$core/ps2_mouse.c" releasetools/test_pckbd_ps2_core.c \
    -o "$work/core"
"$work/core"

mkdir -p "$work/shim/minix"
cat > "$work/shim/minix/drivers.h" <<'DRIVERS'
#ifndef TEST_MINIX_DRIVERS_H
#define TEST_MINIX_DRIVERS_H
#include <stdint.h>
#include <stdio.h>
#include <time.h>
#define _SYSTEM 1
#define OK 0
#define TRUE 1
#define FALSE 0
#define EGENERIC 1
#define KEYBOARD_IRQ 1
#define KBD_AUX_IRQ 12
#define IRQ_REENABLE 1
#ifndef __unused
#define __unused __attribute__((unused))
#endif
#define UNUSED(x) x __attribute__((unused))
#define SPIN_FOR(s,t) for (*(s)=0, (void)(t); *(s)<3; ++*(s))
typedef uint32_t u32_t;
typedef int spin_t;
typedef int minix_timer_t;
typedef int sef_init_info_t;
int sys_inb(int, u32_t *);
int sys_outb(int, int);
int sys_irqsetpolicy(int, int, int *);
int sys_irqenable(int *);
void micro_delay(unsigned);
void panic(const char *, ...) __attribute__((noreturn));
void init_timer(minix_timer_t *);
void set_timer(minix_timer_t *, unsigned, void (*)(int), int);
unsigned sys_hz(void);
void expire_timers(clock_t);
void sef_setcb_init_fresh(int (*)(int, sef_init_info_t *));
void sef_startup(void);
#endif
DRIVERS
cat > "$work/shim/minix/inputdriver.h" <<'INPUTDRIVER'
#include <minix/drivers.h>
#include <minix/input.h>
struct inputdriver {
    void (*idr_leds)(unsigned int leds);
    void (*idr_intr)(unsigned int mask);
    void (*idr_alarm)(clock_t stamp);
};
void inputdriver_announce(unsigned);
void inputdriver_send_event(int, unsigned short, unsigned short, int, int);
void inputdriver_task(struct inputdriver *);
INPUTDRIVER
"${CC:-cc}" -std=c99 -O2 -Wall -Wextra -Werror "$@" \
    -ffunction-sections -fdata-sections -Wl,--gc-sections -include stdint.h \
    -I"$work/shim" -I"$core" -Iminix/include \
    "$core/ps2_mouse.c" "$core/table.c" releasetools/test_pckbd_ps2_irq.c \
    -o "$work/irq"
"$work/irq"

# Compile and relocatably link the actual service source selection, with
# genuine MINIX/NetBSD headers, in both i386 configurations.
sources=$(awk '$1 == "SRCS=" { $1=""; sub(/^ +/,""); print }' "$core/Makefile")
test "$sources" = 'pckbd.c table.c ps2_mouse.c'
mkdir -p "$work/machine"
for dir in sys/arch/i386/include minix/include/arch/i386/include; do
    for header in "$PWD/$dir/"*; do
        ln -sf "$header" "$work/machine/${header##*/}"
    done
done
ln -s "$PWD/sys/arch/i386/include" "$work/i386"
ln -s "$PWD/sys/arch/x86/include" "$work/x86"
ln -s "$PWD/sys/sys/stdint.h" "$work/stdint.h"
for mode in up smp; do
    set --
    [ "$mode" != smp ] || set -- -DCONFIG_SMP -DCONFIG_MAX_CPUS=8
    for source in $sources; do
        object="$work/$mode-$source.o"
        "${CC:-cc}" -m32 -std=gnu99 -O2 -fno-builtin -ffreestanding \
            -D__minix -D__NetBSD__ -D_MINIX -D_MINIX_SYSTEM=1 "$@" \
            -I"$work" -Iminix/include/minix/ipc_abi/legacy -Iminix/include -Iinclude -Isys -Iminix \
            -Wall -Wstrict-prototypes -Wmissing-prototypes -Wpointer-arith \
            -Wreturn-type -Wswitch -Wshadow -Wcast-qual -Wwrite-strings \
            -Wextra -Wno-unused-parameter -Wno-sign-compare -Wno-pointer-sign \
            -Wno-unused -Werror -c "$core/$source" -o "$object"
        LC_ALL=C "${READELF:-readelf}" -h "$object" > "$work/header"
        grep -Eq 'Class:[[:space:]]+ELF32' "$work/header"
        grep -Eq 'Machine:[[:space:]]+Intel 80386' "$work/header"
    done
    "${LD:-ld}" -m elf_i386 -r "$work/$mode-pckbd.c.o" \
        "$work/$mode-table.c.o" "$work/$mode-ps2_mouse.c.o" \
        -o "$work/$mode-linked.o"
    LC_ALL=C "${READELF:-readelf}" -h "$work/$mode-linked.o" > "$work/header"
    grep -Eq 'Class:[[:space:]]+ELF32' "$work/header"
    grep -Eq 'Machine:[[:space:]]+Intel 80386' "$work/header"
    LC_ALL=C "${NM:-nm}" -u "$work/$mode-linked.o" > "$work/imports"
    if grep -Eq 'ps2_mouse_|pckbd_classify_byte|scanmap_' "$work/imports"; then
        echo 'Unresolved PCKBD helper after target service object link' >&2
        exit 1
    fi
    LC_ALL=C "${NM:-nm}" "$work/$mode-linked.o" > "$work/symbols"
    for symbol in main pckbd_classify_byte ps2_mouse_feed ps2_mouse_discard_partial; do
        grep -Eq "[[:space:]]T[[:space:]]+$symbol$" "$work/symbols"
    done
    echo "PASS: actual PCKBD service objects and partial i386 $mode ELF32 link"
done
