#!/bin/sh
# Exercise the actual native VM dispatcher case, input reader and private
# staging orchestration against inert adapters. The ELF64 loader itself
# is independently linked and exercised by test_x86_native_boot_image.sh.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/types.h>
#define OK 0
#define EPERM (-1)
#define EINVAL (-22)
#define EFAULT (-14)
#define ENOMEM (-12)
#define EBUSY (-16)
#define ENOTSUP (-86)
#define EAGAIN (-11)
#define RS_PROC_NR 2
#define VFS_PROC_NR 1
#define PM_PROC_NR 4
#define NONE (-3)
#define PT64_VM_EMPTY 0
#define PT64_VM_SEALED 2
#define VMF_INUSE 1
#define NR_BOOT_MODULES 4
#define NR_PROCS 12
#define TABLE_PAGES 64
#define VM_PT64_OK 0
#define __arraycount(a) (sizeof(a)/sizeof((a)[0]))
#define GRANT_VALID(g) ((g)>=0)
#define MINIX_NATIVE_EXEC_FILE_MAX (1024UL*1024UL)
#define MINIX_NATIVE_EXEC_STACK_MAX (64UL*1024UL)
#define PT64_NATIVE_EXEC_STACK_BYTES (128UL*1024UL)
#define PT64_NATIVE_EXEC_HEAP_BYTES (512UL*1024UL)
#define PT64_BOOT_BIND_PAGES 1024
#define VM_PAGE_SIZE 4096
#define VMPPARAM_NATIVE_RS_IMAGE 6
#define VMPPARAM_NATIVE_RS_PM_IMAGE_CHECK 7
#define MINIX_NATIVE_RS_RELEASE_MAX_PAGES 1024UL
typedef uintptr_t vir_bytes;
typedef uintptr_t phys_bytes;
typedef int endpoint_t, cp_grant_id_t;
typedef struct { int state,pt_tree; } pt_t;
struct vmproc { pt_t vm_pt; int vm_flags,vm_slot,vm_endpoint;
    void *vm_boot; int vm_regions_avl;
    vir_bytes vm_total,vm_boot_heap_floor,vm_boot_heap_brk,vm_boot_heap_limit;
};
static struct vmproc vmproc[NR_PROCS];
struct vm_pt64_page { int unused; };
struct vm_pt64_user_page { vir_bytes va; phys_bytes phys; unsigned prot; };
struct private_pt { struct { size_t count; } arena; };
struct minix_native_exec_stage {
    int file_grant,frame_grant;
    unsigned long file_size,frame_size,stack_top,ps_strings;
};
struct exec_info { char *hdr; size_t hdr_len; off_t filesize; vir_bytes stack_high; size_t stack_size; };
struct libexec_native_image_plan { int unused; };
struct pt64_vm_boot_page { vir_bytes va; phys_bytes phys; unsigned prot; };
struct pt64_vm_boot_service { struct { size_t page_count; } image; };
struct pt64_vm_boot_heap { vir_bytes floor,limit; };
struct pt64_vm_boot_ops {
    int (*alloc)(void *,phys_bytes *,unsigned char **);
    int (*end_write)(void *,phys_bytes,unsigned char *);
    void (*release)(void *,phys_bytes);
    int (*read)(void *,off_t,unsigned char *,size_t);
};
static struct vmproc rs, other;
static struct { int prepared; } exec_pending;
static struct { vir_bytes user_sp; } kernel_boot_info={0x80000000u};
static struct minix_native_exec_stage input;
static int copy_fail, root_fail, loader_fail, snapshot_fail, region_fail, heap_fail;
static unsigned copies, roots, frees, loads, discards, checks, regions, clears;
static void region_init(int *root) { *root=0; }
static struct private_pt *private_slot(pt_t *pt)
{
    static struct private_pt slot={.arena.count=4};
    assert(pt->state==1);
    return &slot;
}
static int vm_pt64_snapshot_user(int *tree,struct vm_pt64_page *seen,
    size_t sc,size_t arena,struct vm_pt64_user_page *out,size_t cap,size_t *count)
{
    assert(tree && seen && sc==TABLE_PAGES && arena==4 && cap==PT64_BOOT_BIND_PAGES);
    checks++;
    if (snapshot_fail) return EFAULT;
    *count=3;
    for (size_t i=0;i<*count;i++)
        out[i]=(struct vm_pt64_user_page){4096*(i+1),123+i,1};
    return VM_PT64_OK;
}
static int map_exec_regions_add(struct vmproc *p,
    const struct vm_pt64_user_page *pages,size_t count)
{
    assert(p!=&vmproc[p->vm_slot] && p->vm_slot>=NR_BOOT_MODULES &&
        p->vm_endpoint==NONE && p->vm_flags==VMF_INUSE && !p->vm_boot &&
        p->vm_pt.state==1 && !p->vm_regions_avl && !p->vm_total);
    assert(count==3 && pages[0].phys==123 && pages[2].phys==125);
    if(region_fail) return ENOMEM;
    p->vm_regions_avl=1;p->vm_total=count*VM_PAGE_SIZE;regions++;
    return OK;
}
static void map_boot_regions_clear(struct vmproc *p)
{
    assert(p->vm_regions_avl==1 && p->vm_total==3*VM_PAGE_SIZE);
    p->vm_regions_avl=0;p->vm_total=0;clears++;
}
static int vm_native_rs_image(struct vmproc *p) { return p==&rs; }
static int sys_safecopyfrom(endpoint_t ep,cp_grant_id_t id,vir_bytes off,vir_bytes to,size_t n)
{
    assert(ep==RS_PROC_NR && to && n);
    copies++;
    if (copy_fail==(int)copies) return EFAULT;
    if (id==7) { assert(!off && n==sizeof(input)); memcpy((void *)to,&input,n); }
    else if (id==8) { assert(off==0 && n==input.file_size); memset((void *)to,'E',n); }
    else if (id==9) { assert(!off && n==input.frame_size); memset((void *)to,'S',n); }
    else return EFAULT;
    return OK;
}
static int pt_new(pt_t *pt)
{
    assert(!pt->state);
    if(root_fail) return ENOMEM;
    pt->state=1; roots++; return OK;
}
static void pt_free(pt_t *pt) { assert(pt->state==1); pt->state=0; frees++; }
static int service_alloc(void *arg,phys_bytes *p,unsigned char **a)
{ (void)arg; (void)p; (void)a; abort(); }
static int service_detach(void *arg,phys_bytes p,unsigned char *a)
{ (void)arg; (void)p; (void)a; abort(); }
static void service_free(void *arg,phys_bytes p) { (void)arg;(void)p;abort(); }
static int pt64_vm_load_exec_image_heap(pt_t *pt,const struct exec_info *ex,
    const struct pt64_vm_boot_ops *ops,void *arg,struct libexec_native_image_plan *plan,
    struct pt64_vm_boot_page *pages,size_t cap,const char *frame,size_t frame_len,
    vir_bytes ps,struct pt64_vm_boot_service *svc,size_t heap_bytes,struct pt64_vm_boot_heap *heap)
{
    unsigned char buf[64];
    assert(pt->state==1 && plan && pages && heap && cap==PT64_BOOT_BIND_PAGES);
    assert(ex->hdr_len==64 && ex->filesize==64 && ex->hdr[0]=='E' &&
        ex->stack_size==PT64_NATIVE_EXEC_STACK_BYTES && ex->stack_high==kernel_boot_info.user_sp);
    assert(frame_len==32 && frame[0]=='S' && ps==input.ps_strings &&
        heap_bytes==PT64_NATIVE_EXEC_HEAP_BYTES);
    assert(ops->alloc==service_alloc && ops->end_write==service_detach &&
        ops->release==service_free);
    assert(ops->read(arg,-1,buf,1)==EINVAL &&
        ops->read(arg,63,buf,2)==EINVAL && ops->read(arg,65,buf,1)==EINVAL);
    loads++;
    int r=ops->read(arg,0,buf,sizeof(buf));
    if(r!=OK) return r;
    assert(buf[0]=='E' && buf[63]=='E');
    if(loader_fail) return ENOMEM;
    svc->image.page_count=3;
    heap->floor=0x100003;
    heap->limit=0x101000+heap_bytes-(heap_fail?1:0);
    pages[0].phys=123; pages[1].phys=124; pages[2].phys=125;
    return OK;
}
static void pt_discard_boot_clone(pt_t *pt,struct pt64_vm_boot_page *p,size_t n)
{
    assert(n==3 && p[0].phys==123 && p[1].phys==124 && p[2].phys==125);
    memset(p,0,n*sizeof(*p)); discards++; pt_free(pt);
}
C
# Include actual private workspace, reader and the two native functions.
sed -n '/^struct native_exec_reader {/,/^native_exec_detach(/p' "$root/minix/servers/vm/arch/x86_64/pagetable.c" | sed '$d' | sed '$d' >> "$tmp/test.c"
for name in native_image_input pt_stage_native_rs_image; do
    awk -v n="$name" '$0 ~ "^" n "\\(" {print "static int";p=1;c++} p{print} p&&/^}/{exit} END{if(c!=1)exit 1}' "$root/minix/servers/vm/arch/x86_64/pagetable.c" >> "$tmp/test.c"
done
cat >> "$tmp/test.c" <<'C'
typedef struct {
    int m_source;
    long VMPCTL_WHO,VMPCTL_PARAM,VMPCTL_M1,VMPCTL_LEN,VMPCTL_FLAGS;
} message;
static int dispatch(struct vmproc *vmp,message *msg)
{
    switch(msg->VMPCTL_PARAM) {
C
sed -n '/case VMPPARAM_NATIVE_RS_IMAGE:/,/case VMPPARAM_NATIVE_EXEC_STAGE:/{/case VMPPARAM_NATIVE_EXEC_STAGE:/!p;}' "$root/minix/servers/vm/exit.c" >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
    default: return EINVAL;
    }
}
static void reset(void)
{
    assert(frees==roots);
    input=(struct minix_native_exec_stage){8,9,64,32,kernel_boot_info.user_sp,kernel_boot_info.user_sp-16};
    rs.vm_pt.state=PT64_VM_SEALED; other.vm_pt.state=PT64_VM_SEALED;
    exec_pending.prepared=copy_fail=root_fail=loader_fail=0;
    snapshot_fail=region_fail=heap_fail=0;
    memset(vmproc,0,sizeof(vmproc));
    copies=roots=frees=loads=discards=checks=regions=clears=0;
}
static message valid(void)
{
    return (message){RS_PROC_NR,RS_PROC_NR,VMPPARAM_NATIVE_RS_IMAGE,7,sizeof(input),0};
}
static void empty_reply(const message *m)
{
    assert(!m->VMPCTL_M1 && !m->VMPCTL_LEN && !m->VMPCTL_FLAGS);
}
int main(void)
{
    reset(); message m=valid();
    m.m_source=VFS_PROC_NR; assert(dispatch(&rs,&m)==EPERM && !copies); empty_reply(&m);
    m=valid();m.VMPCTL_WHO=VFS_PROC_NR;assert(dispatch(&rs,&m)==EPERM && !copies); empty_reply(&m);
    m=valid();m.VMPCTL_FLAGS=1;assert(dispatch(&rs,&m)==EPERM && !copies); empty_reply(&m);
    m=valid();m.VMPCTL_LEN--;assert(dispatch(&rs,&m)==EPERM && !copies); empty_reply(&m);
    m=valid();m.VMPCTL_M1=-1;assert(dispatch(&rs,&m)==EPERM && !copies); empty_reply(&m);
    m=valid();assert(dispatch(&other,&m)==EPERM && !copies); empty_reply(&m);
    m=valid();rs.vm_pt.state=1;assert(dispatch(&rs,&m)==EPERM && !copies); empty_reply(&m);
    m=valid();rs.vm_pt.state=PT64_VM_SEALED;exec_pending.prepared=1;
    assert(dispatch(&rs,&m)==EBUSY && !copies);empty_reply(&m);exec_pending.prepared=0;
    m=valid();input.file_size=MINIX_NATIVE_EXEC_FILE_MAX+1;assert(dispatch(&rs,&m)==EINVAL && copies==1 && !roots); empty_reply(&m);
    reset();m=valid();input.frame_size=MINIX_NATIVE_EXEC_STACK_MAX+1;assert(dispatch(&rs,&m)==EINVAL && copies==1 && !roots); empty_reply(&m);
    reset();m=valid();input.file_grant=-1;assert(dispatch(&rs,&m)==EINVAL && copies==1 && !roots); empty_reply(&m);
    reset();m=valid();input.stack_top--;assert(dispatch(&rs,&m)==EINVAL && copies==1 && !roots); empty_reply(&m);
    for(int i=1;i<=3;i++) {
        reset();m=valid();copy_fail=i;assert(dispatch(&rs,&m)==EFAULT && copies==(unsigned)i && !roots); empty_reply(&m);
    }
    reset();m=valid();root_fail=1;assert(dispatch(&rs,&m)==ENOMEM && copies==3 && !roots); empty_reply(&m);
    reset();m=valid();copy_fail=4;assert(dispatch(&rs,&m)==EFAULT && roots==1 && frees==1 && loads==1 && !discards); empty_reply(&m);
    reset();m=valid();loader_fail=1;assert(dispatch(&rs,&m)==ENOMEM && roots==1 && frees==1 && loads==1 && !discards); empty_reply(&m);
    reset();m=valid();for (int i=NR_BOOT_MODULES;i<NR_PROCS;i++) vmproc[i].vm_flags=VMF_INUSE;
    assert(dispatch(&rs,&m)==EAGAIN && !roots && !copies);empty_reply(&m);
    reset();m=valid();snapshot_fail=1;
    assert(dispatch(&rs,&m)==EFAULT && roots==1 && frees==1 && discards==1 && !regions);empty_reply(&m);
    reset();m=valid();region_fail=1;
    assert(dispatch(&rs,&m)==ENOMEM && roots==1 && frees==1 && discards==1 && !regions);empty_reply(&m);
    reset();m=valid();heap_fail=1;
    assert(dispatch(&rs,&m)==EFAULT && roots==1 && frees==1 && discards==1 && regions==1 && clears==1);empty_reply(&m);
    for(int i=0;i<4;i++) {
        reset();m=valid();assert(dispatch(&rs,&m)==ENOTSUP && roots==1 && frees==1 && loads==1 && discards==1);
        assert(rs.vm_pt.state==PT64_VM_SEALED && !exec_pending.prepared &&
            checks==1 && regions==1 && clears==1);
        for (int j=NR_BOOT_MODULES;j<NR_PROCS;j++)
            assert(!vmproc[j].vm_flags && !vmproc[j].vm_pt.state);
        assert(!m.VMPCTL_M1 && m.VMPCTL_LEN==3 && !m.VMPCTL_FLAGS);
        reset();m=valid();copy_fail=1;assert(dispatch(&rs,&m)==EFAULT && !roots);
        empty_reply(&m);
    }
    /* PM mediation still observes an exact unused slot; no reservation
     * survives the one synchronous release-only transaction. */
    reset();m=valid();m.m_source=PM_PROC_NR;
    assert(dispatch(&rs,&m)==EPERM && !copies);empty_reply(&m);
    m=valid();m.VMPCTL_PARAM=VMPPARAM_NATIVE_RS_PM_IMAGE_CHECK;m.VMPCTL_FLAGS=NR_BOOT_MODULES;
    assert(dispatch(&rs,&m)==EPERM && !copies);empty_reply(&m);
    m=valid();m.m_source=PM_PROC_NR;m.VMPCTL_PARAM=VMPPARAM_NATIVE_RS_PM_IMAGE_CHECK;
    m.VMPCTL_FLAGS=NR_BOOT_MODULES-1;
    assert(dispatch(&rs,&m)==EPERM && !copies);empty_reply(&m);
    m=valid();m.m_source=PM_PROC_NR;m.VMPCTL_PARAM=VMPPARAM_NATIVE_RS_PM_IMAGE_CHECK;
    m.VMPCTL_FLAGS=NR_BOOT_MODULES;vmproc[NR_BOOT_MODULES].vm_flags=VMF_INUSE;
    assert(dispatch(&rs,&m)==EAGAIN && !copies);empty_reply(&m);
    reset();m=valid();m.m_source=PM_PROC_NR;m.VMPCTL_PARAM=VMPPARAM_NATIVE_RS_PM_IMAGE_CHECK;
    m.VMPCTL_FLAGS=NR_BOOT_MODULES+1;
    assert(dispatch(&rs,&m)==ENOTSUP && roots==1 && frees==1 && regions==1 && clears==1);
    assert(m.VMPCTL_LEN==3 && !m.VMPCTL_M1 && !m.VMPCTL_FLAGS);
    for(int j=NR_BOOT_MODULES;j<NR_PROCS;j++) assert(!vmproc[j].vm_flags && !vmproc[j].vm_pt.state);
    puts("PASS: native RS VM descriptor authorization, PM mediation, bounded read grants, detached image and region construction, failure cleanup");
    return 0;
}
C
"${CC:-cc}" -include stdlib.h -std=c17 -Wall -Wextra -Werror "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
