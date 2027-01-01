#!/bin/sh
# Ordinary asynchronous regular-file read completion. Extract the actual
# VM callbacks and kernel reply block with inert local endpoint fixtures;
# no live mappings, privileges, page faults or kernel calls are exercised.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include "checked_range.h"
typedef int endpoint_t;
typedef unsigned long vir_bytes;
typedef uint32_t u32_t;
#define OK 0
#define SUSPEND (-998)
#define NONE (-1)
#define KERNEL (-2)
#define VFS_PROC_NR 2
#define VMF_INUSE 1
#define VMF_EXITING 2
#define VM_PAGE_SIZE 4096
#define PAGE_SIZE 4096
#define VR_WRITABLE 1
#define TRUE 1
#define FALSE 0
#define VMCTL_CLEAR_PAGEFAULT 1
#define VMCTL_MEMREQ_REPLY 2
#define AMF_NOREPLY 1
#define PFERR_NOPAGE(e) (!(e))
#define PFERR_PROT(e) ((e)&1)
#define PFERR_WRITE(e) ((e)&2)
#define PFERR_READ(e) (!PFERR_WRITE(e))
#define IS_VFS_FS_TRANSID(i) ((i)!=0)
#define TRNS_ADD_ID(r,i) ((r)+(i))
#define panic(...) abort()
typedef struct {int m_type, VMV_RESULT;} message;
struct vmproc {endpoint_t vm_endpoint; int vm_flags, vm_major_page_fault, vm_minor_page_fault;};
static struct vmproc vmproc[3]={{1,VMF_INUSE,0,0},{2,VMF_INUSE,0,0},{3,VMF_INUSE,0,0}};
static int mem_type_mappedfile;
struct vir_region {vir_bytes vaddr,length; int flags; int *def_memtype;};
static struct vir_region region={4096,8192,VR_WRITABLE,&mem_type_mappedfile};
typedef void (*vfs_callback_t)(struct vmproc *,message *,void *,void *);
static union {uint64_t align; unsigned char bytes[200];} saved;
static vfs_callback_t pending;
static int delay, maps, kills, clears, replies, sends, result, reject_completion;
static endpoint_t replied;
static int vm_isokendpt(endpoint_t ep,int *p)
{
    for(int i=0;i<3;i++) if(vmproc[i].vm_endpoint==ep && (vmproc[i].vm_flags&VMF_INUSE)) {*p=i;return OK;}
    return EFAULT;
}
static struct vir_region *map_lookup(struct vmproc *p,vir_bytes a,void *unused)
{assert(p==&vmproc[0]);(void)unused;return a>=region.vaddr && a-region.vaddr<region.length?&region:NULL;}
static int queue_io(vfs_callback_t cb,void *state,int n)
{if(delay && cb){delay=0;assert(!pending && n>0 && n<=(int)sizeof(saved.bytes));memcpy(saved.bytes,state,(size_t)n);pending=cb;return SUSPEND;}return OK;}
static int map_pf(struct vmproc *p,struct vir_region *r,vir_bytes off,int wr,vfs_callback_t cb,void *state,int size,int *io)
{assert(p==&vmproc[0] && r==&region && off<region.length && !wr); ++maps;int res=queue_io(cb,state,size);*io=(res==SUSPEND);return res;}
static int map_handle_memory(struct vmproc *p,struct vir_region *r,vir_bytes off,vir_bytes len,int wr,vfs_callback_t cb,void *state,int size)
{assert(p==&vmproc[0] && r==&region && off<region.length && len==VM_PAGE_SIZE && !wr);++maps;return queue_io(cb,state,size);}
#if !MINIX_IPC_CONFIG_NATIVE_AMD64
static int sys_kill(endpoint_t ep,int sig){assert(ep==1 && sig==SIGSEGV);++kills;return OK;}
#endif
static int sys_vmctl(endpoint_t ep,int cmd,int val)
{
    replied=ep;
    if(cmd==VMCTL_CLEAR_PAGEFAULT){
        assert(ep==1);
#if MINIX_IPC_CONFIG_NATIVE_AMD64
        assert(val==0 || val==EFAULT);
        if(!val && reject_completion) return EFAULT;
        if(val==EFAULT) ++kills;
#else
        assert(val==0);
#endif
        ++clears;
    }else{assert(cmd==VMCTL_MEMREQ_REPLY);result=val;++replies;}
    return OK;
}
static void pt_clearmapcache(void){}
static void sys_diagctl_stacktrace(endpoint_t ep){(void)ep;}
static int asynsend3(endpoint_t ep,message *m,int flag){assert(ep==VFS_PROC_NR && flag==AMF_NOREPLY);++sends;result=m->m_type;return OK;}
C
awk '/^struct pf_state \{/ {p=1;n++} /^\/\*===/ {p=0} p{print} END{if(n!=1)exit 1}' "$root/minix/servers/vm/pagefaults.c" >> "$work/test.c"
awk '/^char \*pf_errstr\(/ {p=1;n++} /^void do_pagefaults\(/ {p=0} p{print} END{if(n!=1)exit 1}' "$root/minix/servers/vm/pagefaults.c" >> "$work/test.c"
awk '/^int handle_memory_start\(/ {p=1;n++} p{print} p&&/^}/{p=0} END{if(n!=1)exit 1}' "$root/minix/servers/vm/pagefaults.c" >> "$work/test.c"
awk '/^static int handle_memory_step\(struct hm_state \*hmstate, int retry\)$/ {p=1;n++} p{print} END{if(n!=1)exit 1}' "$root/minix/servers/vm/pagefaults.c" >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static void complete(struct vmproc *target,int status)
{
    assert(pending);
    vfs_callback_t cb=pending; pending=NULL;
    message msg={.VMV_RESULT=status};
    cb(target,&msg,NULL,saved.bytes);
}
static void reset(void)
{
    assert(!pending); vmproc[0].vm_flags=VMF_INUSE; vmproc[2].vm_flags=VMF_INUSE;
    delay=maps=kills=clears=replies=sends=result=reject_completion=0; replied=NONE;
}
int main(void)
{
    for(unsigned i=0;i<32;i++) {
        reset(); delay=1; handle_pagefault(1,4096,0,0);
        assert(maps==1 && !clears && !kills);complete(&vmproc[0],OK);
        assert(maps==2 && clears==1 && !kills);
        reset(); delay=1; handle_pagefault(1,4096,0,0);
        complete(&vmproc[0],EIO);assert(maps==1 && kills==1 && clears==1);
        reset(); delay=1; handle_pagefault(1,4096,0,0);
        vmproc[0].vm_flags|=VMF_EXITING; complete(&vmproc[0],OK);
        assert(maps==1 && !kills && !clears);
        reset(); delay=1;
        assert(handle_memory_start(&vmproc[0],4097,4096,0,KERNEL,3,0,1)==SUSPEND);
        complete(&vmproc[0],OK);assert(maps==3 && replies==1 && replied==3 && result==OK);
        reset(); delay=1;
        assert(handle_memory_start(&vmproc[0],4096,4096,0,KERNEL,3,0,1)==SUSPEND);
        complete(&vmproc[0],EIO);assert(maps==1 && replies==1 && result==EIO);
        reset(); delay=1;
        assert(handle_memory_start(&vmproc[0],4096,4096,0,VFS_PROC_NR,VFS_PROC_NR,10,1)==SUSPEND);
        vmproc[0].vm_flags|=VMF_EXITING;complete(&vmproc[0],OK);
        assert(maps==1 && sends==1 && result==EFAULT+10);
        reset(); delay=1;
        assert(handle_memory_start(&vmproc[0],4096,4096,0,KERNEL,3,0,1)==SUSPEND);
        vmproc[2].vm_flags=0;complete(&vmproc[0],OK);assert(maps==1 && !replies);
        reset(); assert(handle_memory_start(&vmproc[0],4097,0,0,NONE,NONE,0,0)==OK && !maps);
#if MINIX_IPC_CONFIG_NATIVE_AMD64
        reset(); reject_completion=1; handle_pagefault(1,4096,0,0);
        assert(maps==1 && clears==1 && kills==1);
#endif
    }
#if MINIX_IPC_CONFIG_NATIVE_AMD64
    puts("PASS: native file read, cancellation and rejected fault completion (288 cases)");
#else
    puts("PASS: ordinary asynchronous file read, cancellation, exact reply and empty range (256 cases)");
#endif
    return 0;
}
C
# The actual callbacks historically have unused callback arguments.
for native in 0 1; do
    for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
        ${CC:-cc} -std=c17 -Wall -Wextra -Werror -Wno-unused-parameter -O2 $flags \
            -DMINIX_IPC_CONFIG_NATIVE_AMD64="$native" \
            -I"$root/minix/servers/vm" "$work/test.c" -o "$work/test"
        "$work/test" > "$work/ordinary.log"
        tail -1 "$work/ordinary.log"
    done
done
cat > "$work/kernel.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#define OK 0
#define VMSUSPEND (-998)
#define VMCTL_MEMREQ_REPLY 1
#define VMSTYPE_KERNELCALL 1
#define VMSTYPE_DELIVERMSG 2
#define VMSTYPE_MAP 3
#define RTS_VMREQUEST 1
#define MF_KCALL_RESUME 2
#define MF_DELIVERMSG 4
#define RTS_ISSET(p,f) ((p)->flags&(f))
#define RTS_UNSET(p,f) ((p)->flags&=~(f))
#define panic(...) abort()
typedef struct {int SVMCTL_VALUE;} message;
struct proc {int flags,p_misc_flags; struct {int target,vmresult,type;} p_vmrequest;};
static struct proc processes[2];
static int target_present;
static int isokendpt(int ep,int *p)
{if(ep==1){*p=0;return 1;}if(ep==2 && target_present){*p=1;return 1;}return 0;}
#define proc_addr(i) (&processes[i])
static int reply(struct proc *p,message *m_ptr)
{
    int proc_nr;
    struct proc *target;
    switch (VMCTL_MEMREQ_REPLY) {
C
awk '/^[[:space:]]*case VMCTL_MEMREQ_REPLY:/ {p=1;n++} /^[[:space:]]*case VMCTL_KERN_PHYSMAP:/ {p=0} p{print} END{if(n!=1)exit 1}' "$root/minix/kernel/system/do_vmctl.c" >> "$work/kernel.c"
cat >> "$work/kernel.c" <<'C'
    default: abort();
    }
}
int main(void)
{
    struct proc *p=proc_addr(0);
    message msg={.SVMCTL_VALUE=OK};
    for(int i=0;i<32;i++) {
        *p=(struct proc){.flags=RTS_VMREQUEST,.p_vmrequest={2,VMSUSPEND,VMSTYPE_KERNELCALL}};
        target_present=1;assert(reply(p,&msg)==OK && p->p_vmrequest.vmresult==OK &&
            !p->flags && (p->p_misc_flags&MF_KCALL_RESUME));
        *p=(struct proc){.flags=RTS_VMREQUEST,.p_vmrequest={2,VMSUSPEND,VMSTYPE_KERNELCALL}};
        target_present=0;msg.SVMCTL_VALUE=EFAULT;
        assert(reply(p,&msg)==OK && p->p_vmrequest.vmresult==EFAULT &&
            !p->flags && (p->p_misc_flags&MF_KCALL_RESUME));
        /* A successful read and target exit can cross before delivery;
         * completion still reports the ordinary lost-target error. */
        *p=(struct proc){.flags=RTS_VMREQUEST,.p_vmrequest={2,VMSUSPEND,VMSTYPE_KERNELCALL}};
        target_present=0;msg.SVMCTL_VALUE=OK;
        assert(reply(p,&msg)==OK && p->p_vmrequest.vmresult==EFAULT &&
            !p->flags && (p->p_misc_flags&MF_KCALL_RESUME));
        *p=(struct proc){.flags=RTS_VMREQUEST,.p_misc_flags=MF_DELIVERMSG,.p_vmrequest={1,VMSUSPEND,VMSTYPE_DELIVERMSG}};
        msg.SVMCTL_VALUE=OK;assert(reply(p,&msg)==OK && p->p_vmrequest.vmresult==OK && !p->flags);
    }
    puts("PASS: ordinary kernel memory-request completion and retired-target error (128 cases)");
    return 0;
}
C
for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
    ${CC:-cc} -std=c17 -Wall -Wextra -Werror -O2 $flags "$work/kernel.c" -o "$work/kernel"
    "$work/kernel"
done
