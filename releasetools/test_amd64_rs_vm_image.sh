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
#define RS_PROC_NR 2
#define VFS_PROC_NR 1
#define NONE (-3)
#define PT64_VM_SEALED 2
#define GRANT_VALID(g) ((g)>=0)
#define MINIX_NATIVE_EXEC_FILE_MAX (1024UL*1024UL)
#define MINIX_NATIVE_EXEC_STACK_MAX (64UL*1024UL)
#define PT64_NATIVE_EXEC_STACK_BYTES (128UL*1024UL)
#define PT64_NATIVE_EXEC_HEAP_BYTES (512UL*1024UL)
#define PT64_BOOT_BIND_PAGES 1024
#define VM_PAGE_SIZE 4096
#define VMPPARAM_NATIVE_RS_IMAGE 6
#define MINIX_NATIVE_RS_RELEASE_MAX_PAGES 1024UL
typedef uintptr_t vir_bytes;
typedef uintptr_t phys_bytes;
typedef int endpoint_t, cp_grant_id_t;
typedef struct { int state; } pt_t;
struct vmproc { pt_t vm_pt; };
struct minix_native_exec_stage {
    int file_grant,frame_grant;
    unsigned long file_size,frame_size,stack_top,ps_strings;
};
struct exec_info { char *hdr; size_t hdr_len; off_t filesize; vir_bytes stack_high; size_t stack_size; };
struct libexec_native_image_plan { int unused; };
struct pt64_vm_boot_page { vir_bytes va; phys_bytes phys; unsigned prot; };
struct pt64_vm_boot_service { struct { size_t page_count; } image; };
struct pt64_vm_boot_heap { int unused; };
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
static int copy_fail, root_fail, loader_fail;
static unsigned copies, roots, frees, loads, discards;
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
    copies=roots=frees=loads=discards=0;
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
    for(int i=0;i<4;i++) {
        reset();m=valid();assert(dispatch(&rs,&m)==ENOTSUP && roots==1 && frees==1 && loads==1 && discards==1);
        assert(rs.vm_pt.state==PT64_VM_SEALED && !exec_pending.prepared);
        assert(!m.VMPCTL_M1 && m.VMPCTL_LEN==3 && !m.VMPCTL_FLAGS);
        reset();m=valid();copy_fail=1;assert(dispatch(&rs,&m)==EFAULT && !roots);
        empty_reply(&m);
    }
    puts("PASS: native RS VM descriptor authorization, bounded read grants, detached image construction and refusal cleanup");
    return 0;
}
C
"${CC:-cc}" -include stdlib.h -std=c17 -Wall -Wextra -Werror "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
