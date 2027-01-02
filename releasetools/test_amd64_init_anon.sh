#!/bin/sh
# Exercise exact VM and kernel INIT private mapping admission with inert roots.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM
cat >"$tmp/test.c" <<'C'
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#define INIT_PROC_NR 11
#define PM_PROC_NR 0
#define NR_BOOT_MODULES 12
#define NR_PROCS 16
#define VMF_INUSE 1
#define VMF_EXITING 2
#define PT64_VM_SEALED 3
#define USER_PRIV_ID 1
#define SYS_PROC 1
#define EPERM (-1)
#define EINVAL (-22)
#define OK 0
typedef uint64_t phys_bytes;
typedef int endpoint_t;
struct bootinfo {int proc_nr,endpoint;};
struct private_pt {int fork_root;};
struct pt {int state;};
static struct private_pt fork_slot;
static struct private_pt *private_slot(struct pt *pt) { (void)pt;return &fork_slot; }
struct vmproc {
    int vm_slot,vm_endpoint,vm_flags;
    struct bootinfo *vm_boot;
    struct pt vm_pt;
};
static struct vmproc vmproc[NR_PROCS];
static struct bootinfo boot={INIT_PROC_NR,INIT_PROC_NR};
static int endpoint_ok=1, bind_ok=1, prior_owner;
static int native_pt_target(struct pt *pt,endpoint_t *ep,phys_bytes *root)
{
    int slot=pt==&vmproc[INIT_PROC_NR].vm_pt?INIT_PROC_NR:NR_BOOT_MODULES;
    assert(pt==&vmproc[slot].vm_pt);
    *ep=vmproc[slot].vm_endpoint+(endpoint_ok?0:100);*root=4096;return OK;
}
static int pt_bind(struct pt *pt,struct vmproc *p)
{assert(pt==&p->vm_pt);return bind_ok?OK:EINVAL;}
static int vm_native_exec_anon_owner(struct vmproc *p)
{return p==&vmproc[NR_BOOT_MODULES]&&prior_owner;}
struct priv {int s_flags,s_sig_mgr;};
struct proc {int p_nr,p_endpoint,ready;struct priv *p_priv;};
struct service_root {struct proc *owner;int endpoint,retired,exec_image,fork_image;};
static struct proc procs[NR_PROCS];
static struct priv user_priv;
static struct service_root services[NR_PROCS],exec_replacements[NR_PROCS];
static struct {int pending;}exec_start;
#define priv(p) ((p)->p_priv)
static struct priv *priv_addr(int id) {assert(id==USER_PRIV_ID);return &user_priv;}
static struct proc *proc_addr(int nr) {return &procs[nr];}
static int amd64_boot_copy_ready(struct proc *p) {return p->ready;}
static int map_calls;
static int root_anon_map(struct proc *p,struct service_root *slot,uint64_t va,uint64_t pa,int pages,int remove,int user,int cache_remap)
{
    assert(p==proc_addr(p->p_nr)&&slot->owner==p&&va==0x1000&&pa==0x2000&&pages==1&&remove==0&&user==1&&cache_remap==0);
    ++map_calls;
    return OK;
}
C
awk '/^static int vm_native_fork_anon_owner\(/ {p=1} p{print} p&&/^}/{found=1;exit} END{if(!found)exit 1}' "$root/minix/servers/vm/arch/x86_64/pagetable.c" >> "$tmp/test.c"
awk '/^vm_native_user_anon_owner\(/ {p=1;print "int"} p{print} p&&/^}/{found=1;exit} END{if(!found)exit 1}' "$root/minix/servers/vm/arch/x86_64/pagetable.c" >> "$tmp/test.c"
awk '/^service_slot\(/ {p=1;print "static struct service_root *"} p{print} p&&/^}/{found=1;exit} END{if(!found)exit 1}' "$root/minix/kernel/arch/x86_64/boot_vm.c" >> "$tmp/test.c"
awk '/^amd64_boot_user_anon_map\(/ {p=1;print "int"} p{print} p&&/^}/{found=1;exit} END{if(!found)exit 1}' "$root/minix/kernel/arch/x86_64/boot_vm.c" >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
int main(void)
{
    struct vmproc *v=&vmproc[INIT_PROC_NR];
    *v=(struct vmproc){INIT_PROC_NR,INIT_PROC_NR,VMF_INUSE,&boot,{PT64_VM_SEALED}};
    assert(vm_native_user_anon_owner(v));
    v->vm_endpoint++;assert(!vm_native_user_anon_owner(v));v->vm_endpoint--;
    v->vm_flags|=VMF_EXITING;assert(!vm_native_user_anon_owner(v));v->vm_flags^=VMF_EXITING;
    v->vm_pt.state=0;assert(!vm_native_user_anon_owner(v));v->vm_pt.state=PT64_VM_SEALED;
    boot.endpoint++;assert(!vm_native_user_anon_owner(v));boot.endpoint--;
    boot.proc_nr++;assert(!vm_native_user_anon_owner(v));boot.proc_nr--;
    v->vm_boot=NULL;assert(!vm_native_user_anon_owner(v));v->vm_boot=&boot;
    endpoint_ok=0;assert(!vm_native_user_anon_owner(v));endpoint_ok=1;
    bind_ok=0;assert(!vm_native_user_anon_owner(v));bind_ok=1;
    assert(!vm_native_user_anon_owner(&vmproc[INIT_PROC_NR-1]));
    prior_owner=1;assert(vm_native_user_anon_owner(&vmproc[NR_BOOT_MODULES]));
    prior_owner=0;
    struct vmproc *fork=&vmproc[NR_BOOT_MODULES];
    *fork=(struct vmproc){NR_BOOT_MODULES,1234,VMF_INUSE,NULL,{PT64_VM_SEALED}};
    fork_slot.fork_root=1;
    assert(vm_native_user_anon_owner(fork));
    struct proc *p=proc_addr(INIT_PROC_NR);
    *p=(struct proc){INIT_PROC_NR,INIT_PROC_NR,1,&user_priv};
    user_priv.s_sig_mgr=PM_PROC_NR;
    services[INIT_PROC_NR]=(struct service_root){p,INIT_PROC_NR,0,0,0};
    assert(amd64_boot_user_anon_map(p,0x1000,0x2000,1,0)==OK);
    p->p_endpoint++;assert(amd64_boot_user_anon_map(p,0x1000,0x2000,1,0)==EPERM);p->p_endpoint--;
    p->ready=0;assert(amd64_boot_user_anon_map(p,0x1000,0x2000,1,0)==EPERM);p->ready=1;
    user_priv.s_flags=SYS_PROC;assert(amd64_boot_user_anon_map(p,0x1000,0x2000,1,0)==EPERM);user_priv.s_flags=0;
    user_priv.s_sig_mgr++;assert(amd64_boot_user_anon_map(p,0x1000,0x2000,1,0)==EPERM);user_priv.s_sig_mgr--;
    exec_start.pending=1;assert(amd64_boot_user_anon_map(p,0x1000,0x2000,1,0)==EINVAL);exec_start.pending=0;
    procs[INIT_PROC_NR-1].p_nr=INIT_PROC_NR-1;
    assert(amd64_boot_user_anon_map(&procs[INIT_PROC_NR-1],0x1000,0x2000,1,0)==EINVAL);
    assert(map_calls==1);
    p=proc_addr(NR_BOOT_MODULES);
    *p=(struct proc){NR_BOOT_MODULES,1234,1,&user_priv};
    services[NR_BOOT_MODULES]=(struct service_root){p,p->p_endpoint,0,0,0};
    assert(amd64_boot_user_anon_map(p,0x1000,0x2000,1,0)==EINVAL);
    exec_replacements[NR_BOOT_MODULES]=(struct service_root){p,p->p_endpoint,0,1,0};
    memset(&services[NR_BOOT_MODULES],0,sizeof(services[0]));
    assert(amd64_boot_user_anon_map(p,0x1000,0x2000,1,0)==OK);
    memset(&exec_replacements[NR_BOOT_MODULES],0,sizeof(services[0]));
    services[NR_BOOT_MODULES]=(struct service_root){p,p->p_endpoint,0,1,0};
    assert(amd64_boot_user_anon_map(p,0x1000,0x2000,1,0)==OK);
    services[NR_BOOT_MODULES]=(struct service_root){p,p->p_endpoint,0,0,1};
    assert(amd64_boot_user_anon_map(p,0x1000,0x2000,1,0)==OK);
    p->p_endpoint++;
    assert(amd64_boot_user_anon_map(p,0x1000,0x2000,1,0)==EINVAL);
    assert(map_calls==4);
    puts("PASS: native INIT private anonymous root identity, sealed ownership and negative cases");
}
C
${CC:-cc} -std=c17 -Wall -Wextra -Werror "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
