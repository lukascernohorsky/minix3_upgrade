#!/bin/sh
# Real frame layout and native page-fault publication/completion routines.
# Only an ordinary host process model and local synthetic allocated pages;
# privileged exception entry/return instructions are not run on the host.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
mkdir -p "$work/machine" "$work/sys"
ln -s "$root/minix/include/arch/x86_64/include/stackframe.h" "$work/machine/stackframe.h"
printf '#include <stdint.h>\n' > "$work/sys/stdint.h"
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include "native_pagefault.h"
#define NR_BOOT_MODULES 2
#define NR_PROCS 4
#define PM_PROC_NR 0
#define VM_PROC_NR 1
#define USER_PRIV_ID 2
#define SYS_PROC 1
#define RTS_PAGEFAULT 1
#define RTS_SENDING 2
#define RTS_SIG_PENDING 4
#define RTS_ISSET(p,f) ((p)->flags&(f))
#define RTS_SET(p,f) ((p)->flags|=(f))
#define RTS_UNSET(p,f) ((p)->flags&=~(f))
#define OK 0
#define FROM_KERNEL 7
#define VM_PAGEFAULT 123
#define AMD64_BOOTSTRAP_PTE_WRITE UINT64_C(2)
#define panic(...) abort()
typedef uint64_t phys_bytes;
typedef uint32_t u32_t;
struct priv {int s_flags,s_sig_mgr;};
static struct priv ordinary={0,PM_PROC_NR};
struct proc {int p_nr,p_endpoint,flags,ready; struct priv *priv; struct {uint64_t p_cr3;} p_seg;};
#define priv(p) ((p)->priv)
static struct priv *priv_addr(int id){assert(id==USER_PRIV_ID);return &ordinary;}
static struct proc process={2,12,0,1,&ordinary,{0x1000}};
static struct amd64_native_fault_record boot_pagefault[NR_PROCS];
static struct {uint64_t user_end;} kinfo={UINT64_C(1)<<47};
typedef struct {int m_source,m_type; uint64_t VPF_ADDR; u32_t VPF_FLAGS;} message;
static int sent, signals, mapped, writable, queued;
static uint64_t addr;
static message msg;
static int amd64_boot_copy_ready(struct proc *p){return p->ready;}
static int amd64_boot_kernel_active(void){return 1;}
static int vm_lookup(struct proc *p,uint64_t a,phys_bytes *pa,uint64_t *leaf)
{assert(p==&process && a==addr);*pa=0x2000;*leaf=writable?2:0;return mapped?OK:EFAULT;}
static int mini_send(struct proc *p,int dst,message *m,int f)
{assert(p==&process && dst==VM_PROC_NR && f==FROM_KERNEL && (p->flags&RTS_PAGEFAULT));msg=*m;++sent;if(queued)p->flags|=RTS_SENDING;return OK;}
static void cause_sig(int slot,int sig)
{assert(slot==process.p_nr && sig==SIGSEGV && (process.flags&RTS_PAGEFAULT));++signals;process.flags|=RTS_SIG_PENDING;}
C
# Extract only ordinary publication and completion, not the privileged
# CR2 instruction, root switching, or scheduler return.
awk '/^boot_pagefault_user\(struct proc \*p\)/{print "static int";p=1;n++} /^struct stackframe_s \*/&&p{p=0} p{print} END{if(n!=1)exit 1}' \
    "$root/minix/kernel/arch/x86_64/boot_copy.c" >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static void reset(void)
{
    process.flags=0; process.p_endpoint=12; process.p_seg.p_cr3=0x1000;
    memset(boot_pagefault,0,sizeof(boot_pagefault));
    sent=signals=mapped=writable=queued=0;
    addr=UINT64_C(0x100004321);
}
int main(void)
{
    struct amd64_native_fault_frame raw={0};
    struct stackframe_s normal;
    raw.vector=14;raw.error=4; raw.cs=0x23;raw.ss=0x1b;
    raw.pc=UINT64_C(0x200001234);raw.sp=UINT64_C(0x300004567);raw.psw=0x202;
    for(size_t i=0;i<sizeof(raw.gprs)/sizeof(raw.gprs[0]);i++)
        raw.gprs[i]=UINT64_C(0x100000000)+i;
    assert(amd64_native_fault_normalize(&raw,0x23,0x1b,&normal));
    assert(!memcmp(&normal,raw.gprs,sizeof(raw.gprs)) && normal.pc==raw.pc &&
        normal.sp==raw.sp && normal.cs==raw.cs && normal.ss==raw.ss && normal.psw==raw.psw);
    for(unsigned i=0;i<32;i++) {
        reset(); boot_publish_pagefault(&process,addr,4);
        assert(sent==1 && msg.m_source==12 && msg.VPF_ADDR==addr && msg.VPF_FLAGS==4 &&
            msg.m_type==VM_PAGEFAULT && process.flags==RTS_PAGEFAULT);
        mapped=1;
        assert(amd64_boot_complete_pagefault(&process,OK)==OK && !signals && !process.flags);
        assert(!boot_pagefault[2].phase);
        reset(); queued=1; boot_publish_pagefault(&process,addr,6);
        assert(amd64_boot_complete_pagefault(&process,OK)==EINVAL);
        process.flags&=~RTS_SENDING; mapped=writable=1;
        assert(amd64_boot_complete_pagefault(&process,OK)==OK && !process.flags && !signals);
        reset(); boot_publish_pagefault(&process,addr,6);
        mapped=1;
        assert(amd64_boot_complete_pagefault(&process,OK)==EFAULT && process.flags==RTS_PAGEFAULT);
        assert(amd64_boot_complete_pagefault(&process,EFAULT)==OK && signals==1 &&
            process.flags==RTS_SIG_PENDING && boot_pagefault_signal_pending(&process));
        amd64_boot_forget_pagefault(&process); assert(!boot_pagefault_signal_pending(&process));
        reset(); boot_publish_pagefault(&process,addr,4);
        assert(amd64_boot_complete_pagefault(&process,OK)==EFAULT && process.flags==RTS_PAGEFAULT);
        assert(amd64_boot_complete_pagefault(&process,EFAULT)==OK && signals==1);
        reset(); boot_publish_pagefault(&process,addr,4);
        amd64_boot_forget_pagefault(&process); assert(!boot_pagefault[2].phase);
        process.p_endpoint=13;process.flags=0;
        assert(amd64_boot_complete_pagefault(&process,OK)==EINVAL);
        boot_publish_pagefault(&process,addr,6); mapped=writable=1;
        assert(amd64_boot_complete_pagefault(&process,OK)==OK && !process.flags && !signals);
    }
    puts("PASS: native saved data-fault frame, kernel-origin ordinary queue, effective mapping and exact completion (160 lifecycles)");
    return 0;
}
C
for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
    ${CC:-cc} -std=c17 -Wall -Wextra -Werror -O2 $flags -I"$work" \
        -I"$root/minix/kernel/arch/x86_64/include" "$work/test.c" -o "$work/test"
    "$work/test"
done
