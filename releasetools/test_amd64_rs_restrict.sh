#!/bin/sh
# Exercise only the pure permission-monotonicity predicate against
# inert records. No privileged operation or native kernel call is made.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <stdio.h>
#include <string.h>
C
for h in minix/include/minix/config.h minix/include/minix/const.h; do
    awk '$1=="#define" && $2 ~ /^(CHECK_IRQ|CHECK_IO_PORT|CHECK_MEM|NR_IRQ|NR_IO_RANGE|NR_MEM_RANGE)$/ {
        sub(/\/\*.*/, ""); print
    }' "$root/$h" >> "$tmp/test.c"
done
cat >> "$tmp/test.c" <<'C'
#define SYS_CALL_MASK_SIZE 4
typedef int endpoint_t;
#define SELF ((endpoint_t) 123456)
struct io_range { unsigned ior_base, ior_limit; };
struct memory_range { unsigned long mr_base, mr_limit; };
struct priv {
    int s_id, s_proc_nr, s_init_flags, s_sig_mgr, s_bak_sig_mgr;
    short s_flags, s_trap_mask;
    unsigned s_k_call_mask[SYS_CALL_MASK_SIZE];
    int s_nr_irq, s_irq_tab[NR_IRQ];
    int s_nr_io_range;
    struct io_range s_io_tab[NR_IO_RANGE];
    int s_nr_mem_range;
    struct memory_range s_mem_tab[NR_MEM_RANGE];
};
#include "native_rs_restrict.h"
int main(void)
{
    struct priv old, next;
    memset(&old,0,sizeof old);
    old.s_id=2; old.s_proc_nr=2; old.s_sig_mgr=2; old.s_bak_sig_mgr=3;
    old.s_init_flags=1; old.s_flags=CHECK_IRQ|CHECK_IO_PORT|CHECK_MEM|1;
    old.s_trap_mask=3; old.s_k_call_mask[0]=3;
    old.s_nr_irq=1; old.s_irq_tab[0]=1;
    old.s_nr_io_range=1; old.s_io_tab[0]=(struct io_range){16,31};
    old.s_nr_mem_range=1; old.s_mem_tab[0]=(struct memory_range){32,63};
    next=old;
    assert(amd64_rs_policy_restricts(&old,&next));
    next.s_trap_mask=1; next.s_k_call_mask[0]=1;
    next.s_nr_irq=0; next.s_io_tab[0]=(struct io_range){20,24};
    next.s_mem_tab[0]=(struct memory_range){40,40};
    assert(amd64_rs_policy_restricts(&old,&next));
    assert(!amd64_rs_policy_restricts(&next,&old));
    next=old; next.s_id=5;
    assert(!amd64_rs_policy_restricts(&old,&next));
    assert(amd64_rs_policy_issue(&old,&next)==AMD64_RS_POLICY_IDENTITY);
    next=old; next.s_proc_nr=5;
    assert(!amd64_rs_policy_restricts(&old,&next));
    assert(amd64_rs_policy_issue(&old,&next)==AMD64_RS_POLICY_IDENTITY);
    next=old; next.s_sig_mgr=5;
    assert(!amd64_rs_policy_restricts(&old,&next));
    assert(amd64_rs_policy_issue(&old,&next)==AMD64_RS_POLICY_SIGNAL);
    next=old; next.s_init_flags=2;
    assert(!amd64_rs_policy_restricts(&old,&next));
    assert(amd64_rs_policy_issue(&old,&next)==AMD64_RS_POLICY_SIGNAL);
    next=old; next.s_flags &= ~CHECK_IRQ;
    assert(!amd64_rs_policy_restricts(&old,&next));
    assert(amd64_rs_policy_issue(&old,&next)==AMD64_RS_POLICY_FLAGS);
    next=old; next.s_flags |= 2;
    assert(!amd64_rs_policy_restricts(&old,&next));
    assert(amd64_rs_policy_issue(&old,&next)==AMD64_RS_POLICY_FLAGS);
    next=old; next.s_nr_io_range=NR_IO_RANGE+1;
    assert(!amd64_rs_policy_restricts(&old,&next));
    assert(amd64_rs_policy_issue(&old,&next)==AMD64_RS_POLICY_IO);
    next=old; next.s_nr_mem_range=-1;
    assert(!amd64_rs_policy_restricts(&old,&next));
    assert(amd64_rs_policy_issue(&old,&next)==AMD64_RS_POLICY_MEM);
    old.s_flags=1; next=old;
    next.s_flags |= CHECK_IRQ|CHECK_IO_PORT|CHECK_MEM;
    next.s_nr_irq=next.s_nr_io_range=next.s_nr_mem_range=0;
    assert(amd64_rs_policy_restricts(&old,&next));
    next=old; next.s_flags |= CHECK_IRQ;
    next.s_nr_irq=1;
    assert(!amd64_rs_policy_restricts(&old,&next));
    /* A synthetic full endpoint exercises identity-equivalent primary
     * manager representations without any real signal or privilege IPC. */
    old.s_sig_mgr=0x10002; next=old; next.s_sig_mgr=SELF;
    amd64_rs_preserve_self_manager(&old,&next,0x10002);
    assert(next.s_sig_mgr==old.s_sig_mgr && amd64_rs_policy_restricts(&old,&next));
    old.s_sig_mgr=SELF; next=old; next.s_sig_mgr=0x10002;
    amd64_rs_preserve_self_manager(&old,&next,0x10002);
    assert(next.s_sig_mgr==SELF && amd64_rs_policy_restricts(&old,&next));
    next=old; next.s_sig_mgr=2; /* a different full endpoint */
    amd64_rs_preserve_self_manager(&old,&next,0x10002);
    assert(next.s_sig_mgr==2 && !amd64_rs_policy_restricts(&old,&next));
    next=old; next.s_bak_sig_mgr=0x10002;
    amd64_rs_preserve_self_manager(&old,&next,0x10002);
    assert(!amd64_rs_policy_restricts(&old,&next));
    next=old; next.s_init_flags++;
    amd64_rs_preserve_self_manager(&old,&next,0x10002);
    assert(!amd64_rs_policy_restricts(&old,&next));
    /* The shipped service settings and an inert mismatch matrix:
     * exact kernel scheduling values only, no priority zero or migration. */
    assert(amd64_rs_edit_schedule_matches(4,500,-1,4,500,-1,0,0,16));
    assert(amd64_rs_edit_schedule_matches(1,50,0,1,50,0,0,0,16));
    assert(!amd64_rs_edit_schedule_matches(4,500,-1,5,500,-1,0,0,16));
    assert(!amd64_rs_edit_schedule_matches(4,500,-1,4,499,-1,0,0,16));
    assert(!amd64_rs_edit_schedule_matches(4,500,-1,4,500,0,0,0,16));
    assert(!amd64_rs_edit_schedule_matches(4,500,1,4,500,1,0,0,16));
    assert(!amd64_rs_edit_schedule_matches(0,500,0,0,500,0,0,0,16));
    assert(!amd64_rs_edit_schedule_matches(16,500,0,16,500,0,0,0,16));
    assert(!amd64_rs_edit_schedule_matches(4,501,0,4,501,0,0,0,16));
    assert(!amd64_rs_edit_schedule_matches(4,0,0,4,0,0,0,0,16));
    puts("PASS: native RS policy (13 original cases plus five primary SELF equivalence/refusal cases and ten bounded scheduling argument cases)");
    return 0;
}
C
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror ${RS_RESTRICT_TEST_CFLAGS:-} \
    -I"$root/minix/kernel/arch/x86_64/include" "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
