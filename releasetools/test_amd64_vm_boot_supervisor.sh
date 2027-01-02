#!/bin/sh
# Verify ordinary boot lifecycle state transitions with inert local records.
# No live services, kernel calls, access operations or permissions granted.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM
cat >"$tmp/test.c" <<'C'
#include <assert.h>
#include <stdio.h>
#include <string.h>
#define RS_PROC_NR 2
#define VM_PROC_NR 8
#define SRV_SM RS_PROC_NR
#define SELF 123456
#define NONE -1
#define ROOT_SYS_PROC 1
#define SYS_PROC 2
#define VM_SYS_PROC 4
#define RTS_NO_PRIV 8
#define RS_INIT 0x70c
#define OK 0
struct priv { int s_proc_nr,s_id,s_flags,s_sig_mgr,s_bak_sig_mgr,s_init_flags; };
struct proc { int p_endpoint,p_rts_flags,ready; struct priv *p_priv; };
typedef struct { int m_source,m_type; struct {int result;} m_rs_init; } message;
static struct proc rs,vm,other;
static struct priv rp,vp;
static struct proc *proc_addr(int n) { assert(n==RS_PROC_NR || n==VM_PROC_NR);return n==RS_PROC_NR?&rs:&vm; }
static int static_priv_id(int n) {return n+1;}
#define priv(p) ((p)->p_priv)
#define RTS_ISSET(p,f) ((p)->p_rts_flags&(f))
static int amd64_boot_copy_ready(struct proc *p) {return p->ready;}
C
awk '/^_Static_assert\(SRV_SM==RS_PROC_NR/ {p=1} p && /^static vir_bytes boot_rs_priv_input;/ {p=0; found=1} p {print} END{if(!found)exit 1}' "$root/minix/kernel/arch/x86_64/boot_copy.c" >>"$tmp/test.c"
cat >>"$tmp/test.c" <<'C'
static void reset(void)
{
    boot_vm_init_received=boot_vm_supervisor_done=0;
    rp=(struct priv){RS_PROC_NR,static_priv_id(RS_PROC_NR),ROOT_SYS_PROC|SYS_PROC,SELF,NONE,7};
    vp=(struct priv){VM_PROC_NR,static_priv_id(VM_PROC_NR),VM_SYS_PROC|SYS_PROC,SELF,NONE,5};
    rs=(struct proc){RS_PROC_NR,0,1,&rp}; vm=(struct proc){VM_PROC_NR,0,1,&vp}; other=rs;
}
static message init(void) {return (message){VM_PROC_NR,RS_INIT,{OK}};}
int main(void)
{
    message m=init();
    reset(); boot_vm_finish_supervisor(&rs);
    assert(vp.s_sig_mgr==SELF && !boot_vm_supervisor_done);
    boot_vm_note_init(&rs,&m);assert(boot_vm_init_received && vp.s_sig_mgr==SELF);
    struct priv before=vp;
    boot_vm_finish_supervisor(&rs);
    assert(boot_vm_supervisor_done && vp.s_sig_mgr==SRV_SM);
    before.s_sig_mgr=SRV_SM; assert(!memcmp(&vp,&before,sizeof(vp)));
    /* The handoff happens only once; it is not a newer edit operation. */
    vp.s_sig_mgr=SELF; boot_vm_note_init(&rs,&m);boot_vm_finish_supervisor(&rs);
    assert(vp.s_sig_mgr==SELF);
    reset();m.m_rs_init.result=1;boot_vm_note_init(&rs,&m);boot_vm_finish_supervisor(&rs);
    assert(vp.s_sig_mgr==SELF && !boot_vm_init_received);
    reset();m=init();m.m_type=0;boot_vm_note_init(&rs,&m);boot_vm_finish_supervisor(&rs);
    assert(vp.s_sig_mgr==SELF && !boot_vm_init_received);
    reset();m=init();m.m_source=RS_PROC_NR;boot_vm_note_init(&rs,&m);boot_vm_finish_supervisor(&rs);
    assert(vp.s_sig_mgr==SELF && !boot_vm_init_received);
    reset();m=init();boot_vm_note_init(&other,&m);boot_vm_finish_supervisor(&other);
    assert(vp.s_sig_mgr==SELF && !boot_vm_init_received);
    reset();vm.ready=0;boot_vm_note_init(&rs,&m);boot_vm_finish_supervisor(&rs);
    assert(vp.s_sig_mgr==SELF && !boot_vm_init_received);
    reset();boot_vm_note_init(&rs,&m);rs.ready=0;boot_vm_finish_supervisor(&rs);
    assert(vp.s_sig_mgr==SELF && !boot_vm_supervisor_done);
    reset();boot_vm_note_init(&rs,&m);vp.s_sig_mgr=NONE;boot_vm_finish_supervisor(&rs);
    assert(vp.s_sig_mgr==NONE && !boot_vm_supervisor_done);
    reset();boot_vm_note_init(&rs,&m);vm.p_endpoint+=0x8000;boot_vm_finish_supervisor(&rs);
    assert(vp.s_sig_mgr==SELF && !boot_vm_supervisor_done);
    reset();boot_vm_note_init(&rs,&m);vp.s_id++;boot_vm_finish_supervisor(&rs);
    assert(vp.s_sig_mgr==SELF && !boot_vm_supervisor_done);
    puts("PASS: fixed initial VM supervisor lifecycle, no other record change");
    return 0;
}
C
${CC:-cc} ${VM_BOOT_SUPERVISOR_TEST_CFLAGS:-} -std=c17 -Wall -Wextra -Werror "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
