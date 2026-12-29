#!/bin/sh
# Check the actual common privilege-update validator and atomic refusal
# using inert data structures only; no kernel calls or real privileges.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM
src=$root/minix/kernel/system/do_privctl.c
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#define OK 0
#define PRIV_DEBUG 0
C
for h in minix/include/minix/config.h minix/include/minix/const.h; do
    awk '$1=="#define" && $2 ~ /^(CHECK_IRQ|CHECK_IO_PORT|CHECK_MEM|NR_IRQ|NR_IO_RANGE|NR_MEM_RANGE)$/ {
        sub(/\/\*.*/, ""); print
    }' "$root/$h" >> "$tmp/test.c"
done
cat >> "$tmp/test.c" <<'C'
struct io_range { unsigned ior_base, ior_limit; };
struct memory_range { unsigned long mr_base, mr_limit; };
typedef struct { unsigned bits[4]; } sys_map_t;
struct priv {
    int s_flags, s_init_flags, s_sig_mgr, s_bak_sig_mgr;
    int s_nr_irq, s_irq_tab[NR_IRQ];
    int s_nr_io_range;
    struct io_range s_io_tab[NR_IO_RANGE];
    int s_nr_mem_range;
    struct memory_range s_mem_tab[NR_MEM_RANGE];
    short s_trap_mask;
    sys_map_t s_ipc_to;
    unsigned s_k_call_mask[4];
};
struct proc { struct priv *p_priv; };
#define priv(rp) ((rp)->p_priv)
static unsigned mask_writes;
static void fill_sendto_mask(struct proc *rp, sys_map_t *map)
{
    ++mask_writes; priv(rp)->s_ipc_to=*map;
}
C
for fn in validate_priv_update update_priv; do
    awk -v name="$fn" '
    $0 ~ "^static int " name "\\(" && $0 !~ /;$/ {active=1; found++}
    active {print}
    active && $0=="}" {active=0; done++}
    END {if(found!=1 || done!=1 || active) exit 1}' "$src" >> "$tmp/test.c"
done
cat >> "$tmp/test.c" <<'C'
int main(void)
{
    struct priv target, original, proposed;
    struct proc rp={&target};
    memset(&target,0,sizeof target);
    target.s_flags=CHECK_IRQ|CHECK_IO_PORT|CHECK_MEM;
    target.s_init_flags=1;
    target.s_nr_irq=1;
    target.s_irq_tab[0]=1;
    target.s_nr_io_range=1;
    target.s_io_tab[0].ior_base=16;
    target.s_io_tab[0].ior_limit=16;
    target.s_nr_mem_range=1;
    target.s_mem_tab[0].mr_base=32;
    target.s_mem_tab[0].mr_limit=32;
    memcpy(&original,&target,sizeof original);
    for (int kind=0;kind<3;++kind) {
        for (int edge=0;edge<2;++edge) {
            memcpy(&proposed,&original,sizeof proposed);
            /* Different ordinary metadata must not become visible if
             * any later count is invalid. No real process is modified. */
            proposed.s_init_flags=2;
            if (kind==0) proposed.s_nr_irq=edge ? NR_IRQ+1 : -1;
            if (kind==1) proposed.s_nr_io_range=edge ? NR_IO_RANGE+1 : -1;
            if (kind==2) proposed.s_nr_mem_range=edge ? NR_MEM_RANGE+1 : -1;
            assert(validate_priv_update(&proposed)==EINVAL);
            assert(update_priv(&rp,&proposed)==EINVAL);
            assert(!memcmp(&original,&target,sizeof original));
            assert(mask_writes==0);
        }
    }
    memcpy(&proposed,&original,sizeof proposed);
    assert(update_priv(&rp,&proposed)==OK);
    assert(!memcmp(&original,&target,sizeof original) && mask_writes==1);
    /* A valid ordinary restriction to zero entries remains supported. */
    proposed.s_nr_irq=0; proposed.s_nr_io_range=0; proposed.s_nr_mem_range=0;
    assert(update_priv(&rp,&proposed)==OK);
    assert(!target.s_nr_irq && !target.s_nr_io_range && !target.s_nr_mem_range);
    assert(mask_writes==2);
    puts("PASS: common update validation precedes mutation, six refusals leave the synthetic target unchanged");
    return 0;
}
C
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror ${PRIV_TEST_CFLAGS:-} "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
# The fresh-service path must likewise validate before slot allocation.
awk '
/case SYS_PRIV_SET_SYS:/ {active=1}
active && /validate_priv_update\(&priv\)/ {validate=NR}
active && /get_priv\(rp, priv_id\)/ {alloc=NR; active=0}
END {if (!validate || !alloc || validate>=alloc) exit 1}
' "$src"
echo 'PASS: fresh-service validation precedes privilege allocation'
