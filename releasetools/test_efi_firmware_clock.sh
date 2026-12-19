#!/bin/sh
# Exercise production EFI-time encoding and startup fallback with synthetic input.
set -eu
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/clock.c" <<'C'
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <assert.h>
typedef size_t UINTN;
typedef struct { uint16_t Year; uint8_t Month, Day, Hour, Minute, Second; int16_t TimeZone; } EFI_TIME;
#define copy_bytes memcpy
C
sed -n '/^efi_clock_arg(const EFI_TIME/,/^}/p' sys/arch/i386/stand/efiboot/minix_efi.c > "$work/body"
echo 'static int' >> "$work/clock.c"
cat "$work/body" >> "$work/clock.c"
cat >> "$work/clock.c" <<'C'
int main(void) {
    EFI_TIME t={2028,2,29,12,34,56,0};
    char out[64]={0};
    assert(efi_clock_arg(&t,out,sizeof(out)));
    assert(!strcmp(out," efi_clock=202802291234.56 efi_clock_utc=1"));
    t.TimeZone=2047;
    assert(efi_clock_arg(&t,out,sizeof(out)));
    assert(!strcmp(out," efi_clock=202802291234.56"));
    t.TimeZone=60; assert(!efi_clock_arg(&t,out,sizeof(out)));
    t.TimeZone=0; t.Year=2027; assert(!efi_clock_arg(&t,out,sizeof(out)));
    t.Year=2028; t.Month=13; assert(!efi_clock_arg(&t,out,sizeof(out)));
    t.Month=2; assert(!efi_clock_arg(&t,out,10));
}
C
cc -std=c99 -Wall -Wextra -Werror "$work/clock.c" -o "$work/clock"
"$work/clock"
sed -n '/^efi_fallback_clock()/,/^)/p' etc/rc.minix > "$work/fallback"
. "$work/fallback"
sysenv() {
    case "$1" in efi_clock) printf '%s\n' "$stamp" ;; efi_clock_utc) echo "$utc" ;; esac
}
date() { printf '%s\n' "$*" > "$work/args"; return "$date_rc"; }
stamp=202802291234.56; utc=1; date_rc=0
efi_fallback_clock
test "$(cat "$work/args")" = "-u -n $stamp"
utc=0; efi_fallback_clock
test "$(cat "$work/args")" = "-n $stamp"
date_rc=1
if efi_fallback_clock; then exit 1; fi
stamp=malicious
if efi_fallback_clock; then exit 1; fi
echo 'EFI firmware clock fixtures passed'
