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
typedef uint64_t u64_t;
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
#define VMPTYPE_CHECK 3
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
struct fdref {int fd;};
static struct fdref file={7};
struct vir_region {vir_bytes vaddr,length; int flags; int *def_memtype; u32_t id;
    struct {struct {int inited;struct fdref *fdref;u64_t offset;} file;} param;};
static struct vir_region region;
typedef void (*vfs_callback_t)(struct vmproc *,message *,void *,void *);
static union {uint64_t align; unsigned char bytes[200];} saved;
static vfs_callback_t pending;
static int delay, maps, kills, clears, replies, sends, result, reject_completion, discarded;
static endpoint_t replied;
static int vm_isokendpt(endpoint_t ep,int *p)
{
    for(int i=0;i<3;i++) if(vmproc[i].vm_endpoint==ep && (vmproc[i].vm_flags&VMF_INUSE)) {*p=i;return OK;}
    return EFAULT;
}
static struct vir_region *map_lookup(struct vmproc *p,vir_bytes a,void *unused)
{assert(p==&vmproc[0]);(void)unused;return a>=region.vaddr && a-region.vaddr<region.length?&region:NULL;}
static void map_discard_file_placeholder(struct vir_region *r, vir_bytes off)
{assert(r==&region && off<r->length);++discarded;}
static int queue_io(vfs_callback_t cb,void *state,int n)
{if(delay && cb){delay=0;assert(!pending && n>0 && n<=(int)sizeof(saved.bytes));memcpy(saved.bytes,state,(size_t)n);pending=cb;return SUSPEND;}return OK;}
static int map_pf(struct vmproc *p,struct vir_region *r,vir_bytes off,int wr,vfs_callback_t cb,void *state,int size,int *io)
{assert(p==&vmproc[0] && r==&region && off<region.length); (void)wr; ++maps;int res=queue_io(cb,state,size);*io=(res==SUSPEND);return res;}
static int map_handle_memory(struct vmproc *p,struct vir_region *r,vir_bytes off,vir_bytes len,int wr,vfs_callback_t cb,void *state,int size)
{assert(p==&vmproc[0] && r==&region && off<region.length && len==VM_PAGE_SIZE);(void)wr;++maps;return queue_io(cb,state,size);}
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
static int get_pending, get_target;
static int sys_vmctl_get_memreq(endpoint_t *who,vir_bytes *mem,vir_bytes *len,
    int *wrflag,endpoint_t *who_s,vir_bytes *mem_s,endpoint_t *requestor)
{
    if(!get_pending) return ENOENT;
    get_pending=0; *who=get_target; *mem=4096; *len=4096;
    *wrflag=0; *who_s=NONE; *mem_s=0; *requestor=3;
    return VMPTYPE_CHECK;
}
static void pt_clearmapcache(void){}
static void sys_diagctl_stacktrace(endpoint_t ep){(void)ep;}
static int asynsend3(endpoint_t ep,message *m,int flag){assert(ep==VFS_PROC_NR && flag==AMF_NOREPLY);++sends;result=m->m_type;return OK;}
C
awk '/^struct pending_file_page \{/ {p=1;n++} /^\/\*===/ {p=0} p{print} END{if(n!=1)exit 1}' "$root/minix/servers/vm/pagefaults.c" >> "$work/test.c"
awk '/^char \*pf_errstr\(/ {p=1;n++} /^void do_pagefaults\(/ {p=0} p{print} END{if(n!=1)exit 1}' "$root/minix/servers/vm/pagefaults.c" >> "$work/test.c"
awk '/^int handle_memory_start\(/ {p=1;n++} p{print} p&&/^}/{p=0} END{if(n!=1)exit 1}' "$root/minix/servers/vm/pagefaults.c" >> "$work/test.c"
awk '/^void do_memory\(void\)/ {p=1;n++} p{print} p&&/^}/{p=0} END{if(n!=1)exit 1}' "$root/minix/servers/vm/pagefaults.c" >> "$work/test.c"
awk '/^static int handle_memory_step\(struct hm_state \*hmstate, int retry\)$/ {p=1;n++} p{print} END{if(n!=1)exit 1}' "$root/minix/servers/vm/pagefaults.c" >> "$work/test.c"
awk '/^static u32_t region_next_id\(/ {p=1;n++} p{print} p&&/^}/{exit} END{if(n!=1)exit 1}' "$root/minix/servers/vm/region.c" >> "$work/test.c"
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
    delay=maps=kills=clears=replies=sends=result=reject_completion=discarded=0; replied=NONE;
    file.fd=7;
    region=(struct vir_region){.vaddr=4096,.length=8192,.flags=VR_WRITABLE,
        .def_memtype=&mem_type_mappedfile,.id=1,.param.file={1,&file,0}};
}
static void replace_backing(unsigned change)
{
    switch(change) {
    case 0: region.id=2; break; /* new region, otherwise identical */
    case 1: region.param.file.offset+=VM_PAGE_SIZE; break;
    case 2: file.fd=8; break;
    case 3: region.length=0; break;
    case 4: region.param.file.inited=0; break;
    case 5: region.flags=0; break; /* permissions changed */
    default: abort();
    }
}
int main(void)
{
    u32_t last=0;
    assert(region_next_id(&last)==1 && region_next_id(&last)==2);
    last=UINT32_MAX-1;
    assert(region_next_id(&last)==UINT32_MAX);
    assert(region_next_id(&last)==0 && region_next_id(&last)==0 && last==UINT32_MAX);
    for(unsigned i=0;i<32;i++) {
        reset(); delay=1; handle_pagefault(1,4096,0,0);
        assert(maps==1 && !clears && !kills);complete(&vmproc[0],OK);
        assert(maps==2 && clears==1 && !kills && !discarded);
        reset(); delay=1; handle_pagefault(1,4096,0,0);
        complete(&vmproc[0],EIO);assert(maps==1 && kills==1 && clears==1 && discarded==1);
        reset(); delay=1; handle_pagefault(1,4096,0,0);
        vmproc[0].vm_flags|=VMF_EXITING; complete(&vmproc[0],OK);
        assert(maps==1 && !kills && !clears);
        reset(); delay=1;
        assert(handle_memory_start(&vmproc[0],4097,4096,0,KERNEL,3,0,1)==SUSPEND);
        complete(&vmproc[0],OK);assert(maps==3 && replies==1 && replied==3 && result==OK);
        reset(); delay=1;
        assert(handle_memory_start(&vmproc[0],4096,4096,0,KERNEL,3,0,1)==SUSPEND);
        complete(&vmproc[0],EIO);assert(maps==1 && replies==1 && result==EIO && discarded==1);
        reset(); delay=1;
        assert(handle_memory_start(&vmproc[0],4096,4096,0,VFS_PROC_NR,VFS_PROC_NR,10,1)==SUSPEND);
        vmproc[0].vm_flags|=VMF_EXITING;complete(&vmproc[0],OK);
        assert(maps==1 && sends==1 && result==EFAULT+10);
        reset(); delay=1;
        assert(handle_memory_start(&vmproc[0],4096,4096,0,KERNEL,3,0,1)==SUSPEND);
        vmproc[2].vm_flags=0;complete(&vmproc[0],OK);assert(maps==1 && !replies);
        reset(); assert(handle_memory_start(&vmproc[0],4097,0,0,NONE,NONE,0,0)==OK && !maps);
        reset(); delay=1;
        assert(handle_memory_start(&vmproc[0],4096,4096,0,KERNEL,3,0,1)==SUSPEND);
        vmproc[2].vm_flags|=VMF_EXITING; complete(&vmproc[0],OK);
        assert(maps==1 && replies==1 && result==EFAULT);
        reset(); get_pending=1; get_target=7; do_memory();
        assert(!maps && replies==1 && result==EFAULT && replied==3);
        reset(); get_pending=1; get_target=1; vmproc[0].vm_flags|=VMF_EXITING; do_memory();
        assert(!maps && replies==1 && result==EFAULT);
        reset(); get_pending=1; get_target=1; vmproc[2].vm_flags|=VMF_EXITING; do_memory();
        assert(!maps && replies==1 && result==EFAULT);
        reset(); get_pending=1; get_target=1; vmproc[2].vm_flags=0; do_memory();
        assert(!maps && !replies);
        reset(); get_pending=1; get_target=1; do_memory();
        assert(maps==1 && replies==1 && result==OK && replied==3);
        /* A successful VFS read is not permission to retry against a
         * replacement region, changed backing or revoked permission. */
        for(unsigned change=0;change<6;change++) {
            reset(); delay=1;handle_pagefault(1,4096,2,0);
            replace_backing(change);complete(&vmproc[0],OK);
            assert(maps==1 && kills==1 && clears==1);
            reset();delay=1;
            assert(handle_memory_start(&vmproc[0],4096,4096,1,KERNEL,3,0,1)==SUSPEND);
            replace_backing(change);complete(&vmproc[0],OK);
            assert(maps==1 && replies==1 && result==EFAULT && replied==3);
        }
        /* Shrinking a prefix preserves the absolute file offset of the
         * retained page. A different region ID would be rejected. */
        reset();delay=1;handle_pagefault(1,8192,0,0);
        region.vaddr+=VM_PAGE_SIZE;region.length-=VM_PAGE_SIZE;
        region.param.file.offset+=VM_PAGE_SIZE;
        complete(&vmproc[0],OK);assert(maps==2 && !kills && clears==1);
        reset();delay=1;
        assert(handle_memory_start(&vmproc[0],8192,4096,0,KERNEL,3,0,1)==SUSPEND);
        region.vaddr+=VM_PAGE_SIZE;region.length-=VM_PAGE_SIZE;
        region.param.file.offset+=VM_PAGE_SIZE;
        complete(&vmproc[0],OK);assert(maps==2 && replies==1 && result==OK);
        /* A later page may suspend again: snapshot its own file offset,
         * not the offset of the already completed first page. */
        reset();delay=1;
        assert(handle_memory_start(&vmproc[0],4096,8192,0,KERNEL,3,0,1)==SUSPEND);
        delay=1;complete(&vmproc[0],OK);assert(maps==3 && pending && !replies);
        complete(&vmproc[0],OK);assert(maps==4 && replies==1 && result==OK);
#if MINIX_IPC_CONFIG_NATIVE_AMD64
        reset(); reject_completion=1; handle_pagefault(1,4096,0,0);
        assert(maps==1 && clears==1 && kills==1);
#endif
    }
#if MINIX_IPC_CONFIG_NATIVE_AMD64
    puts("PASS: native file read, cancellation, mapping identity and rejected fault completion (960 cases)");
#else
    puts("PASS: ordinary asynchronous file read, cancellation, mapping identity and exact reply (928 cases)");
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
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#define OK 0
#define NONE (-1)
#define VM_PROC_NR 5
#define SIGKMEM 7
#define VMSUSPEND (-998)
#define VMCTL_MEMREQ_GET 1
#define VMCTL_MEMREQ_REPLY 2
#define VMPTYPE_CHECK 3
#define VMSTYPE_KERNELCALL 1
#define VMSTYPE_DELIVERMSG 2
#define VMSTYPE_MAP 3
#define RTS_VMREQUEST 1
#define RTS_NO_ENDPOINT 2
#define MF_KCALL_RESUME 2
#define MF_DELIVERMSG 4
#define RTS_ISSET(p,f) ((p)->flags&(f))
#define RTS_SET(p,f) ((p)->flags|=(f))
#define RTS_UNSET(p,f) ((p)->flags&=~(f))
#define panic(...) abort()
typedef unsigned long vir_bytes;
typedef struct {int target,flag,requestor;vir_bytes start,length;} wire;
typedef struct {int SVMCTL_VALUE,SVMCTL_MRG_TARGET,SVMCTL_MRG_FLAG;
    vir_bytes SVMCTL_MRG_ADDR,SVMCTL_MRG_LENGTH;void *SVMCTL_MRG_REQUESTOR;
    wire m_vmctl_memreq;} message;
struct proc {int flags,p_misc_flags,p_endpoint,filtered,live;
    struct {int target,vmresult,type,req_type;struct proc *nextrequestor;
        struct {struct {vir_bytes start,length;int writeflag;} check;} params;
    } p_vmrequest;
};
static struct proc processes[6], *vmrequest;
static int notifications;
static int isokendpt(int ep,int *p)
{for(int i=0;i<6;i++) if(processes[i].live && processes[i].p_endpoint==ep){*p=i;return 1;}return 0;}
#define proc_addr(i) (&processes[i])
static int send_sig(int ep,int sig){assert(ep==VM_PROC_NR && sig==SIGKMEM);++notifications;return OK;}
static int allow_ipc_filtered_memreq(struct proc *rp,struct proc *target)
{assert(target->live && !(target->flags&RTS_NO_ENDPOINT));return !rp->filtered;}
#if MINIX_IPC_CONFIG_NATIVE_AMD64
static void minix_vmctl_pack_check(wire *w,int target,vir_bytes start,vir_bytes len,int flag,int requester,int second)
{assert(second==NONE);*w=(wire){target,flag,requester,start,len};}
#endif
C
awk '/^void vm_suspend\(/ {p=1;n++} p{print} p&&/^}/{p=0} END{if(n!=1)exit 1}' "$root/minix/kernel/proc.c" >> "$work/kernel.c"
awk '/^static void clear_memreq\(struct proc \*rp\)$/ {p=1;n++} p{print} p&&/^}/{p=0} END{if(n!=1)exit 1}' "$root/minix/kernel/system.c" >> "$work/kernel.c"
cat >> "$work/kernel.c" <<'C'
static int vmctl(struct proc *p,int op,message *m_ptr)
{
    int proc_nr;
    struct proc *target,*rp,**rpp;
    switch (op) {
C
awk '/^[[:space:]]*case VMCTL_MEMREQ_GET:/ {p=1;n++} /^[[:space:]]*case VMCTL_KERN_PHYSMAP:/ {p=0} p{print} END{if(n!=1)exit 1}' "$root/minix/kernel/system/do_vmctl.c" >> "$work/kernel.c"
cat >> "$work/kernel.c" <<'C'
    default: abort();
    }
}
static void reset(void)
{
    vmrequest=NULL;notifications=0;
    for(int i=0;i<6;i++) processes[i]=(struct proc){.p_endpoint=100+i,.live=1};
}
int main(void)
{
    struct proc *a=proc_addr(0),*b=proc_addr(1),*c=proc_addr(2),
        *target=proc_addr(3),*other=proc_addr(4);
    for(int i=0;i<32;i++) {
        reset();
        /* Previous result cannot masquerade as an in-flight reply. */
        a->p_vmrequest.vmresult=VMSUSPEND;
        vm_suspend(a,target,4096,4096,VMSTYPE_KERNELCALL,1);
        message msg={.SVMCTL_VALUE=OK};
        assert(a->p_vmrequest.vmresult==OK && notifications==1);
        assert(vmctl(a,VMCTL_MEMREQ_REPLY,&msg)==EINVAL && vmrequest==a);
        assert(vmctl(a,VMCTL_MEMREQ_GET,&msg)==VMPTYPE_CHECK);
        assert(!vmrequest && !a->p_vmrequest.nextrequestor &&
            a->p_vmrequest.vmresult==VMSUSPEND);
#if MINIX_IPC_CONFIG_NATIVE_AMD64
        assert(msg.m_vmctl_memreq.target==target->p_endpoint &&
            msg.m_vmctl_memreq.requestor==a->p_endpoint &&
            msg.m_vmctl_memreq.start==4096 && msg.m_vmctl_memreq.length==4096 &&
            msg.m_vmctl_memreq.flag==1);
#else
        assert(msg.SVMCTL_MRG_TARGET==target->p_endpoint &&
            (intptr_t)msg.SVMCTL_MRG_REQUESTOR==a->p_endpoint &&
            msg.SVMCTL_MRG_ADDR==4096 && msg.SVMCTL_MRG_LENGTH==4096 &&
            msg.SVMCTL_MRG_FLAG==1);
#endif
        msg.SVMCTL_VALUE=VMSUSPEND;
        assert(vmctl(a,VMCTL_MEMREQ_REPLY,&msg)==EINVAL && a->flags==RTS_VMREQUEST);
        msg.SVMCTL_VALUE=OK;
        assert(vmctl(a,VMCTL_MEMREQ_REPLY,&msg)==OK && !a->flags &&
            a->p_vmrequest.vmresult==OK && (a->p_misc_flags&MF_KCALL_RESUME));
        assert(vmctl(a,VMCTL_MEMREQ_REPLY,&msg)==EINVAL);
        /* Skip a filtered live request, cancel a retired target in the
         * middle, and still dispatch the next unrelated live request. */
        reset();
        vm_suspend(c,other,16384,4096,VMSTYPE_KERNELCALL,0);
        vm_suspend(b,target,8192,4096,VMSTYPE_KERNELCALL,0);
        vm_suspend(a,other,4096,4096,VMSTYPE_KERNELCALL,0);
        a->filtered=1;
        if(i%2) target->p_endpoint+=1000; /* generation changed */
        else target->flags=RTS_NO_ENDPOINT;
        assert(vmctl(a,VMCTL_MEMREQ_GET,&msg)==VMPTYPE_CHECK);
        assert(vmrequest==a && !a->p_vmrequest.nextrequestor);
        assert(!b->flags && b->p_vmrequest.vmresult==EFAULT &&
            !b->p_vmrequest.nextrequestor && (b->p_misc_flags&MF_KCALL_RESUME));
        assert(c->flags==RTS_VMREQUEST && c->p_vmrequest.vmresult==VMSUSPEND);
        assert(vmctl(a,VMCTL_MEMREQ_GET,&msg)==ENOENT);
        a->filtered=0;
        assert(vmctl(a,VMCTL_MEMREQ_GET,&msg)==VMPTYPE_CHECK && !vmrequest);
        assert(vmctl(c,VMCTL_MEMREQ_REPLY,&msg)==OK);
        other->flags=RTS_NO_ENDPOINT;
        assert(vmctl(a,VMCTL_MEMREQ_REPLY,&msg)==OK && a->p_vmrequest.vmresult==EFAULT);
        /* An ordinary successful I/O completion cannot authorize a
         * target that disappeared after the request was delivered. */
        reset();vm_suspend(a,target,4096,4096,VMSTYPE_KERNELCALL,0);
        assert(vmctl(a,VMCTL_MEMREQ_GET,&msg)==VMPTYPE_CHECK);
        target->live=0;
        assert(vmctl(a,VMCTL_MEMREQ_REPLY,&msg)==OK &&
            a->p_vmrequest.vmresult==EFAULT && !a->flags);
        reset();vm_suspend(a,target,4096,4096,VMSTYPE_KERNELCALL,0);
        assert(vmctl(a,VMCTL_MEMREQ_GET,&msg)==VMPTYPE_CHECK);
        msg.SVMCTL_VALUE=EIO;
        assert(vmctl(a,VMCTL_MEMREQ_REPLY,&msg)==OK && a->p_vmrequest.vmresult==EIO);
        msg.SVMCTL_VALUE=OK;
        reset();vm_suspend(a,a,4096,4096,VMSTYPE_DELIVERMSG,1);
        a->p_misc_flags=MF_DELIVERMSG;
        assert(vmctl(a,VMCTL_MEMREQ_GET,&msg)==VMPTYPE_CHECK);
        assert(vmctl(a,VMCTL_MEMREQ_REPLY,&msg)==OK && !a->flags && a->p_misc_flags==MF_DELIVERMSG);
        /* Requester retirement removes queued state and rejects an old
         * reply; in-flight retirement has the same terminal state. */
        reset();vm_suspend(a,target,4096,4096,VMSTYPE_KERNELCALL,0);
        vm_suspend(b,other,4096,4096,VMSTYPE_KERNELCALL,0);
        clear_memreq(a);
        assert(vmrequest==b && !b->p_vmrequest.nextrequestor && !a->p_vmrequest.nextrequestor);
        assert(vmctl(a,VMCTL_MEMREQ_REPLY,&msg)==EINVAL);
        assert(vmctl(b,VMCTL_MEMREQ_GET,&msg)==VMPTYPE_CHECK);
        clear_memreq(b);
        assert(!b->flags && b->p_vmrequest.vmresult==EFAULT &&
            vmctl(b,VMCTL_MEMREQ_REPLY,&msg)==EINVAL);
    }
    puts("PASS: actual kernel VM request queue, filtering, retirement and completion (32 lifecycle rounds)");
    return 0;
}
C
for native in 0 1; do
    for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
        ${CC:-cc} -std=c17 -Wall -Wextra -Werror -Wno-int-to-pointer-cast -O2 $flags \
            -DMINIX_IPC_CONFIG_NATIVE_AMD64="$native" "$work/kernel.c" -o "$work/kernel"
        "$work/kernel"
    done
done
