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
#include "native_frame_roles.h"
#define NR_BOOT_MODULES 2
#define NR_PROCS 4
#define PM_PROC_NR 0
#define VM_PROC_NR 1
#define USER_PRIV_ID 2
#define SYS_PROC 1
#define RTS_PAGEFAULT 1
#define RTS_SENDING 2
#define RTS_SIG_PENDING 4
#define RTS_RECEIVING 8
#define INIT_PROC_NR 0
#define MFS_PROC_NR 3
#define PAGE 4096
#define LIMIT (64*PAGE)
#define AMD64_BOOTSTRAP_PAGE_SIZE PAGE
#define MINIX_AMD64_USER_ANON_BASE UINT64_C(0x52000000)
#define MINIX_AMD64_USER_ANON_END UINT64_C(0x53000000)
#define MINIX_AMD64_BOOT_ANON_BASE UINT64_C(0x50000000)
#define MINIX_AMD64_BOOT_ANON_END UINT64_C(0x51000000)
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
struct proc {int p_nr,p_endpoint,flags,ready; struct priv *priv; struct {uint64_t p_cr3;} p_seg; int p_getfrom_e;};
#define priv(p) ((p)->priv)
static struct priv *priv_addr(int id){assert(id==USER_PRIV_ID);return &ordinary;}
static struct proc process={2,12,0,1,&ordinary,{0x1000},0};
static struct proc vm,others[NR_PROCS],*initial_vm=&vm,*proc_ptr=&vm;
#define get_cpulocal_var(x) (x)
static struct proc *proc_addr(int slot)
{ return slot==2 ? &process : slot==VM_PROC_NR ? &vm : &others[slot]; }
static struct amd64_native_fault_record boot_pagefault[NR_PROCS];
struct minix_amd64_boot_memory {uint64_t mm_base_addr,mm_length;};
static struct {uint64_t user_end; int mmap_size; struct minix_amd64_boot_memory memmap[1];}
    kinfo={UINT64_C(1)<<47,1,{{PAGE,LIMIT-PAGE}}};
typedef struct {int m_source,m_type; uint64_t VPF_ADDR; u32_t VPF_FLAGS;} message;
static int sent, signals, mapped, writable, queued;
static uint64_t addr;
static unsigned char self_frames[LIMIT/PAGE/8],cache_frames[LIMIT/PAGE/8];
static uint16_t cache_readers[LIMIT/PAGE];
static struct amd64_native_frame_roles frame_roles={self_frames,cache_frames,LIMIT/PAGE,cache_readers};
enum { VM_PT64_OK, VM_PT64_MISSING, VM_PT64_NOMEM };
enum { VM_PT64_USER=1, VM_PT64_WRITE=2 };
struct vm_pt64_mapping { uint64_t phys; unsigned prot; };
struct vm_pt64_user_page {uint64_t va,phys;unsigned prot;};
struct vm_pt64_undo {uint64_t *slot,before;};
struct vm_pt64_page {uint64_t phys;};
struct vm_pt64_workspace {
    struct vm_pt64_undo *undo;size_t undo_capacity;
    struct vm_pt64_page *allocated;size_t allocated_capacity;
};
#define __arraycount(a) (sizeof(a)/sizeof((a)[0]))
#define VM_PT64_UNDO_PER_PAGE 4
#define VM_PT64_ALLOC_PER_PAGE 3
struct vm_pt64 {struct {uint64_t va;struct vm_pt64_mapping leaf;} entries[8];};
struct service_root {
    struct proc *owner; int endpoint,exec_image,fork_image;
    uint64_t service_heap_limit,service_heap_end;
    struct {struct {struct vm_pt64 pt_tree;} pt;} arena;
};
static struct service_root service;
static struct {int pending;} exec_start;
static int map_nomem;
static struct service_root *service_slot(struct proc *p)
{ assert(p==&process || p==&others[MFS_PROC_NR]); return &service; }
static int service_matches(struct proc *p)
{ return p==service.owner && p->p_endpoint==service.endpoint && p->p_seg.p_cr3==0x1000; }
static int vm_pt64_lookup(struct vm_pt64 *pt,uint64_t va,struct vm_pt64_mapping *leaf)
{
    assert(pt==&service.arena.pt.pt_tree);
    for (unsigned i=0;i<8;i++) if (pt->entries[i].va==va) {
        *leaf=pt->entries[i].leaf; return VM_PT64_OK;
    }
    return VM_PT64_MISSING;
}
static int vm_pt64_map(struct vm_pt64 *pt,uint64_t va,uint64_t pa,unsigned prot)
{
    assert(pt==&service.arena.pt.pt_tree);
    struct vm_pt64_mapping old;
    assert(vm_pt64_lookup(pt,va,&old)==VM_PT64_MISSING);
    if (map_nomem) return VM_PT64_NOMEM;
    for (unsigned i=0;i<8;i++) if (!pt->entries[i].va) {
        pt->entries[i].va=va;pt->entries[i].leaf=(struct vm_pt64_mapping){pa,prot};
        ++mapped;writable=!!(prot&VM_PT64_WRITE);return VM_PT64_OK;
    }
    return VM_PT64_NOMEM;
}
static int vm_pt64_replace_user_pages(struct vm_pt64 *pt,
    const struct vm_pt64_user_page *page,size_t count,
    const struct vm_pt64_workspace *space)
{
    assert(pt==&service.arena.pt.pt_tree && count==1);
    assert(space->undo_capacity>=VM_PT64_UNDO_PER_PAGE &&
        space->allocated_capacity>=VM_PT64_ALLOC_PER_PAGE);
    if(map_nomem)return VM_PT64_NOMEM;
    for(unsigned i=0;i<8;i++) if(pt->entries[i].va==page->va) {
        pt->entries[i].leaf=(struct vm_pt64_mapping){page->phys,page->prot};
        writable=!!(page->prot&VM_PT64_WRITE);
        return VM_PT64_OK;
    }
    return VM_PT64_MISSING;
}
static int vm_pt64_unmap_range(struct vm_pt64 *pt,uint64_t va,size_t pages,int recycle)
{
    assert(pt==&service.arena.pt.pt_tree && recycle);
    for (size_t j=0;j<pages;j++) {
        for (unsigned i=0;i<8;i++) if (pt->entries[i].va==va+j*PAGE) {
            memset(&pt->entries[i],0,sizeof(pt->entries[i]));--mapped;break;
        }
    }
    if (!mapped) writable=0;
    return VM_PT64_OK;
}
static message msg;
static int amd64_boot_copy_ready(struct proc *p){return p->ready;}
static int amd64_boot_kernel_active(void){return 1;}
static int vm_lookup(struct proc *p,uint64_t a,phys_bytes *pa,uint64_t *leaf)
{
    assert(p==&process && a==addr);
    struct vm_pt64_mapping actual;
    if(vm_pt64_lookup(&service.arena.pt.pt_tree,a&~(uint64_t)(PAGE-1),&actual)==VM_PT64_OK) {
        *pa=actual.phys+(a&(PAGE-1));*leaf=(actual.prot&VM_PT64_WRITE)?2:0;return OK;
    }
    *pa=0x2000;*leaf=writable?2:0;return mapped?OK:EFAULT;
}
static int mini_send(struct proc *p,int dst,message *m,int f)
{assert(p==&process && dst==VM_PROC_NR && f==FROM_KERNEL && (p->flags&RTS_PAGEFAULT));msg=*m;++sent;if(queued)p->flags|=RTS_SENDING;return OK;}
static void cause_sig(int slot,int sig)
{assert(slot==process.p_nr && sig==SIGSEGV && (process.flags&RTS_PAGEFAULT));++signals;process.flags|=RTS_SIG_PENDING;}
C
# Extract only ordinary publication and completion, not the privileged
# CR2 instruction, root switching, or scheduler return.
awk '/^boot_pagefault_user\(struct proc \*p\)/{print "static int";p=1;n++} /^struct stackframe_s \*/&&p{p=0} p{print} END{if(n!=1)exit 1}' \
    "$root/minix/kernel/arch/x86_64/boot_copy.c" >> "$work/test.c"
# Exercise the exact kernel mapping admission and page publication body.
# Page table operations in this fixture are ordinary inert one-page storage.
awk '/^root_anon_map\(/{print "static int";p=1;n++} p{print} p&&/^}/{exit} END{if(n!=1)exit 1}' \
    "$root/minix/kernel/arch/x86_64/boot_vm.c" >> "$work/test.c"
awk '/^amd64_boot_mfs_cache_reattach\(/{print "int";p=1;n++} p{print} p&&/^}/{exit} END{if(n!=1)exit 1}' \
    "$root/minix/kernel/arch/x86_64/boot_vm.c" >> "$work/test.c"
awk '/^amd64_boot_user_anon_map\(/{print "int";p=1;n++} p{print} p&&/^}/{exit} END{if(n!=1)exit 1}' \
    "$root/minix/kernel/arch/x86_64/boot_vm.c" >> "$work/test.c"
awk '/^amd64_boot_user_cache_map\(/{print "int";p=1;n++} p{print} p&&/^}/{exit} END{if(n!=1)exit 1}' \
    "$root/minix/kernel/arch/x86_64/boot_vm.c" >> "$work/test.c"
cat >> "$work/test.c" <<'C'
/* The real COW coordinator calls the internal exact-fault transfer.
 * This inert fixture represents only one ordinary source and destination. */
static unsigned char cow_data[PAGE],cow_written[PAGE];
static int cow_store_error;
static int amd64_boot_cache_cow_transfer(struct proc *p,uint64_t va,void *data,int write)
{
    assert(p==&process && amd64_boot_fault_allows_cache_cow(p,va));
    struct vm_pt64_mapping leaf;
    assert(vm_pt64_lookup(&service.arena.pt.pt_tree,va,&leaf)==VM_PT64_OK);
    if(write) {
        assert(leaf.prot==(VM_PT64_USER|VM_PT64_WRITE));
        if(cow_store_error)return EFAULT;
        memcpy(cow_written,data,PAGE);
    } else {
        assert(leaf.prot==VM_PT64_USER);
        memcpy(data,cow_data,PAGE);
    }
    return OK;
}
C
awk '/^amd64_boot_user_cache_cow\(/{print "int";p=1;n++} p{print} p&&/^}/{exit} END{if(n!=1)exit 1}' \
    "$root/minix/kernel/arch/x86_64/boot_vm.c" >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static void reset(void)
{
    process.flags=0; process.p_endpoint=12; process.p_seg.p_cr3=0x1000;
    process.p_getfrom_e=0;
    memset(&service,0,sizeof(service));
    service.owner=&process;service.endpoint=process.p_endpoint;service.exec_image=1;
    memset(self_frames,0,sizeof(self_frames));memset(cache_frames,0,sizeof(cache_frames));memset(cache_readers,0,sizeof(cache_readers));
    map_nomem=0;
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
    for (unsigned i=0;i<32;i++) {
        reset();
        uint64_t va=MINIX_AMD64_USER_ANON_BASE+(i%8)*PAGE, pa=2*PAGE;
        addr=va+123; queued=i%2;
        service.exec_image=!(i%2);service.fork_image=i%2;
        boot_publish_pagefault(&process,addr,i%2 ? 6 : 4);
        if (queued) {
            assert(!amd64_boot_fault_allows_private_map(&process,va,1));
            process.flags&=~RTS_SENDING; /* VM received the ordinary message */
        }
        assert(amd64_boot_fault_allows_private_map(&process,va,1));
        assert(amd64_boot_user_anon_map(&process,va,pa,1,0)==OK);
        assert(mapped && writable && amd64_frame_mapped(&frame_roles,pa/PAGE));
        assert(!amd64_frame_available(&frame_roles,pa/PAGE));
        assert(amd64_boot_complete_pagefault(&process,OK)==OK && !process.flags);
        assert(!amd64_boot_fault_allows_private_map(&process,va,1));
        /* The user's subsequent ordinary synchronous munmap returns the page. */
        process.flags=RTS_RECEIVING;process.p_getfrom_e=VM_PROC_NR;
        assert(amd64_boot_user_anon_map(&process,va,0,1,1)==OK);
        assert(!mapped && amd64_frame_available(&frame_roles,pa/PAGE));

        reset();addr=va+123;map_nomem=1;
        boot_publish_pagefault(&process,addr,6);
        assert(amd64_boot_user_anon_map(&process,va,pa,1,0)==ENOMEM);
        assert(!mapped && amd64_frame_available(&frame_roles,pa/PAGE));
        assert(amd64_boot_fault_allows_private_map(&process,va,1));
        assert(amd64_boot_complete_pagefault(&process,EFAULT)==OK && signals==1);
        assert(!amd64_boot_fault_allows_private_map(&process,va,1));
    }
    for (unsigned i=0;i<32;i++) {
        reset();
        const uint64_t va=MINIX_AMD64_USER_ANON_BASE+(i%8)*PAGE,pa=2*PAGE;
        struct vm_pt64_mapping actual;
        addr=va+123;
        self_frames[0]|=1u<<2;
        assert(amd64_frame_pin(&frame_roles,2));
        assert(amd64_boot_user_cache_map(&process,va,pa,0)==EPERM); /* no request */
        assert(amd64_boot_user_cache_map(&process,va,pa,1)==ENOENT);
        assert(!mapped && !amd64_frame_readers(&frame_roles,2));
        boot_publish_pagefault(&process,addr,4);
        assert(amd64_boot_user_cache_map(&process,va+PAGE,pa,0)==EPERM);
        assert(amd64_boot_user_cache_map(&process,va,3*PAGE,0)==EPERM);
        map_nomem=1;
        assert(amd64_boot_user_cache_map(&process,va,pa,0)==ENOMEM);
        assert(!mapped && !amd64_frame_readers(&frame_roles,2));
        map_nomem=0;
        assert(amd64_boot_user_cache_map(&process,va,pa,0)==OK);
        assert(mapped==1 && !writable && amd64_frame_readers(&frame_roles,2)==1);
        assert(vm_pt64_lookup(&service.arena.pt.pt_tree,va,&actual)==VM_PT64_OK &&
            actual.phys==pa && actual.prot==VM_PT64_USER);
        assert(amd64_boot_user_cache_map(&process,va,pa,0)==EEXIST);
        assert(amd64_boot_complete_pagefault(&process,OK)==OK);
        /* A later read-only memory check needs no fault receipt and
         * must prove the live leaf without incrementing its references. */
        for (unsigned repeat=0;repeat<4;repeat++)
            assert(amd64_boot_user_cache_map(&process,va,pa,1)==OK);
        assert(amd64_boot_user_cache_map(&process,va,3*PAGE,1)==EFAULT);
        assert(amd64_boot_user_cache_map(&process,va+PAGE,pa,1)==ENOENT);
        process.ready=0;
        assert(amd64_boot_user_cache_map(&process,va,pa,1)==EPERM);
        process.ready=1;
        process.p_seg.p_cr3=0x2000;
        assert(amd64_boot_user_cache_map(&process,va,pa,1)==EPERM);
        process.p_seg.p_cr3=0x1000;
        process.p_endpoint++;
        assert(amd64_boot_user_cache_map(&process,va,pa,1)==EPERM);
        process.p_endpoint--;
        proc_ptr=&process;
        assert(amd64_boot_user_cache_map(&process,va,pa,1)==EPERM);
        proc_ptr=initial_vm;
        /* An existing leaf with the wrong protections cannot be accepted
         * merely because its PA belongs to the cache. */
        for (unsigned j=0;j<8;j++) {
            if (service.arena.pt.pt_tree.entries[j].va!=va) continue;
            service.arena.pt.pt_tree.entries[j].leaf.prot|=VM_PT64_WRITE;
            assert(amd64_boot_user_cache_map(&process,va,pa,1)==EFAULT);
            service.arena.pt.pt_tree.entries[j].leaf.prot=VM_PT64_USER;
        }
        assert(mapped==1 && amd64_frame_readers(&frame_roles,2)==1);
        /* Two ordinary views of the same cache frame. */
        process.flags=RTS_RECEIVING;process.p_getfrom_e=VM_PROC_NR;
        assert(amd64_boot_user_cache_map(&process,va+PAGE,pa,0)==OK);
        assert(mapped==2 && amd64_frame_readers(&frame_roles,2)==2);
        assert(amd64_boot_user_anon_map(&process,va+2*PAGE,pa,1,0)==EEXIST);
        assert(amd64_boot_user_anon_map(&process,va,0,1,1)==OK);
        assert(mapped==1 && amd64_frame_readers(&frame_roles,2)==1);
        assert(vm_pt64_lookup(&service.arena.pt.pt_tree,va+PAGE,&actual)==VM_PT64_OK && actual.phys==pa);
        /* The cache and its MFS leaf can disappear independently. */
        self_frames[0]&=~(1u<<2);
        assert(amd64_frame_unpin(&frame_roles,2));
        assert(!amd64_frame_available(&frame_roles,2));
        assert(amd64_boot_user_cache_map(&process,va,pa,0)==EPERM);
        assert(amd64_boot_user_cache_map(&process,va+PAGE,pa,1)==OK);
        assert(amd64_frame_readers(&frame_roles,2)==1);
        assert(amd64_boot_user_anon_map(&process,va+PAGE,0,1,1)==OK);
        assert(!mapped && amd64_frame_available(&frame_roles,2));
        /* One unmap request may retire two aliases of the same PA. */
        reset();process.flags=RTS_RECEIVING;process.p_getfrom_e=VM_PROC_NR;
        self_frames[0]|=1u<<2;assert(amd64_frame_pin(&frame_roles,2));
        assert(amd64_boot_user_cache_map(&process,va,pa,0)==OK);
        assert(amd64_boot_user_cache_map(&process,va+PAGE,pa,0)==OK);
        assert(amd64_boot_user_anon_map(&process,va,0,2,1)==OK);
        assert(!mapped && !amd64_frame_readers(&frame_roles,2));
        assert(amd64_frame_mapped(&frame_roles,2) && amd64_frame_cached(&frame_roles,2));
        reset();addr=va+123;boot_publish_pagefault(&process,addr,6);
        self_frames[0]|=1u<<2;assert(amd64_frame_pin(&frame_roles,2));
        assert(amd64_boot_user_cache_map(&process,va,pa,0)==EPERM);
        assert(!mapped && !amd64_frame_readers(&frame_roles,2));
    }
    for (unsigned i=0;i<32;i++) {
        reset();
        /* Ordinary MFS returns its sole writer while two independently
         * admitted file readers keep the pinned frame. Reattachment
         * restores only the MFS leaf, leaving both read counts intact. */
        struct proc *mfs=&others[MFS_PROC_NR];
        *mfs=(struct proc){MFS_PROC_NR,MFS_PROC_NR,RTS_RECEIVING,1,
            &ordinary,{0x1000},VM_PROC_NR};
        service.owner=mfs;service.endpoint=MFS_PROC_NR;
        uint64_t va=MINIX_AMD64_BOOT_ANON_BASE+(i%8)*PAGE,pa=2*PAGE;
        self_frames[0]|=1u<<2;
        assert(amd64_frame_pin(&frame_roles,2));
        assert(amd64_frame_share(&frame_roles,2));
        assert(amd64_frame_share(&frame_roles,2));
        self_frames[0]&=~(1u<<2);
        assert(amd64_frame_cache_with_readers(&frame_roles,2));
        assert(!amd64_frame_cache_only(&frame_roles,2));
        assert(amd64_boot_mfs_cache_reattach(mfs,va,pa,1)==OK);
        struct vm_pt64_mapping actual;
        assert(vm_pt64_lookup(&service.arena.pt.pt_tree,va,&actual)==VM_PT64_OK &&
            actual.phys==pa && actual.prot==(VM_PT64_USER|VM_PT64_WRITE));
        assert(amd64_frame_mapped(&frame_roles,2) &&
            amd64_frame_cached(&frame_roles,2) && amd64_frame_readers(&frame_roles,2)==2);
        assert(root_anon_map(mfs,&service,va,0,1,1,0,0)==OK);
        assert(amd64_frame_cache_with_readers(&frame_roles,2) &&
            amd64_frame_readers(&frame_roles,2)==2);
        assert(amd64_frame_unshare(&frame_roles,2) &&
            amd64_frame_unshare(&frame_roles,2) &&
            amd64_frame_cache_only(&frame_roles,2));
        assert(amd64_frame_unpin(&frame_roles,2) && amd64_frame_available(&frame_roles,2));
    }
    for(unsigned i=0;i<32;i++) {
        reset();
        uint64_t va=MINIX_AMD64_USER_ANON_BASE+(i%6)*PAGE;
        const uint64_t oldpa=2*PAGE,newpa=3*PAGE;
        struct vm_pt64_mapping actual;
        addr=va+123;
        self_frames[0]|=1u<<2;
        assert(amd64_frame_pin(&frame_roles,2));
        /* Two ordinary views of the canonical cache block. */
        process.flags=RTS_RECEIVING;process.p_getfrom_e=VM_PROC_NR;
        assert(amd64_boot_user_cache_map(&process,va,oldpa,0)==OK);
        assert(amd64_boot_user_cache_map(&process,va+PAGE,oldpa,0)==OK);
        process.flags=0;process.p_getfrom_e=0;
        boot_publish_pagefault(&process,addr,7);
        assert(amd64_boot_fault_allows_cache_cow(&process,va));
        /* A transient resource error does not consume either owner. */
        map_nomem=1;
        assert(amd64_boot_user_cache_cow(&process,va,newpa,2)==ENOMEM);
        assert(amd64_frame_readers(&frame_roles,2)==2 &&
            amd64_frame_available(&frame_roles,3));
        assert(vm_pt64_lookup(&service.arena.pt.pt_tree,va,&actual)==VM_PT64_OK &&
            actual.phys==oldpa && actual.prot==VM_PT64_USER);
        map_nomem=0;
        memset(cow_data,0x41,PAGE);memset(cow_written,0,PAGE);cow_store_error=1;
        assert(amd64_boot_user_cache_cow(&process,va,newpa,2)==EFAULT);
        assert(vm_pt64_lookup(&service.arena.pt.pt_tree,va,&actual)==VM_PT64_OK &&
            actual.phys==oldpa && actual.prot==VM_PT64_USER);
        assert(amd64_frame_readers(&frame_roles,2)==2 && amd64_frame_available(&frame_roles,3));
        cow_store_error=0;
        assert(amd64_boot_user_cache_cow(&process,va,newpa,2)==OK);
        assert(!memcmp(cow_data,cow_written,PAGE));
        assert(vm_pt64_lookup(&service.arena.pt.pt_tree,va,&actual)==VM_PT64_OK &&
            actual.phys==newpa && actual.prot==(VM_PT64_USER|VM_PT64_WRITE));
        assert(vm_pt64_lookup(&service.arena.pt.pt_tree,va+PAGE,&actual)==VM_PT64_OK &&
            actual.phys==oldpa && actual.prot==VM_PT64_USER);
        assert(amd64_frame_mapped(&frame_roles,3) &&
            amd64_frame_cached(&frame_roles,2) && amd64_frame_mapped(&frame_roles,2) &&
            amd64_frame_readers(&frame_roles,2)==1);
        assert(amd64_boot_complete_pagefault(&process,OK)==OK);
        process.flags=RTS_RECEIVING;process.p_getfrom_e=VM_PROC_NR;
        assert(amd64_boot_user_anon_map(&process,va,0,2,1)==OK);
        assert(amd64_frame_available(&frame_roles,3) &&
            !amd64_frame_readers(&frame_roles,2) &&
            amd64_frame_mapped(&frame_roles,2) && amd64_frame_cached(&frame_roles,2));
    }
    puts("PASS: exact ordinary file COW leaf replaces one reader; other reader and MFS survive (32 lifecycles)");
    puts("PASS: MFS writer reattachment retains two RO aliases (32 ordinary lifecycles)");
    puts("PASS: actual native RO cache map/unmap, two aliases, exact resident verification, allocation and admission failures (32 lifecycles)");
    puts("PASS: native private missing-page publication, normal unmap and allocation failure (64 lifecycles)");
    puts("PASS: native saved data-fault frame, kernel-origin ordinary queue, effective mapping and exact completion (160 lifecycles)");
    return 0;
}
C
for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
    ${CC:-cc} -std=c17 -Wall -Wextra -Werror -O2 $flags -I"$work" \
        -I"$root/minix/kernel/arch/x86_64/include" "$work/test.c" -o "$work/test"
    "$work/test"
done
