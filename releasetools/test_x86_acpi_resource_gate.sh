#!/bin/sh
# Exercise the exact architecture guard with an inert system-call counter.
# No firmware access, physical mapping or real privilege operation.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
src="$root/minix/drivers/power/acpi/acpi.c"
awk '/^static int init_mem_priv\(void\)/ { on=1 }
     on { print }
     on && /^}/ { exit }' "$src" > "$tmp/gate.inc"
cat > "$tmp/test.c" <<'EOT'
#include <stdint.h>
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#ifdef LEGACY_MODEL
#undef __x86_64__
#else
#ifndef __x86_64__
#define __x86_64__ 1
#endif
#endif
#define SELF (-1)
#define SYS_PRIV_ADD_MEM 4
struct minix_mem_range { uint64_t mr_base, mr_limit; };
static unsigned requests;
#ifdef LEGACY_MODEL
static int sys_privctl(int who, int op, struct minix_mem_range *r)
{
    assert(who == SELF && op == SYS_PRIV_ADD_MEM);
    assert(r != NULL);
    ++requests;
    return EPERM;
}
#endif
#include "gate.inc"
int main(void)
{
#ifdef LEGACY_MODEL
    assert(init_mem_priv()==EPERM && requests==1);
#else
    assert(init_mem_priv()==ENOTSUP && requests==0);
#endif
    puts("PASS: architecture resource guard (inert host model)");
}
EOT
for model in native legacy; do
    flags=
    [ "$model" != legacy ] || flags=-DLEGACY_MODEL
    ${CC:-cc} -std=c99 -O1 -Wall -Wextra -Werror $flags -I"$tmp" "$tmp/test.c" -o "$tmp/$model"
    "$tmp/$model"
done
