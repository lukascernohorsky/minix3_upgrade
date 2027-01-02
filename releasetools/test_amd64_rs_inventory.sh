#!/bin/sh
# Run the actual RS identity and heap inventory routines with inert mappings.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/test.c" <<'C'
#include <stdint.h>
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#define RS_PROC_NR 2
#define VMF_INUSE 1
#define VMF_EXITING 2
#define PT64_VM_INACTIVE 1
#define PT64_VM_SEALED 2
#define VM_PAGE_SIZE 4096
#define MINIX_AMD64_BOOT_ALLOC_LIMIT 0x100000
#define VM_PT64_USER 1
#define VM_PT64_WRITE 2
#define SERVICE_HEAP_PAGES 4
#define OK 0
typedef uintptr_t vir_bytes;
typedef uint64_t phys_bytes;
struct vm_pt64_user_page { vir_bytes va; phys_bytes phys; unsigned prot; };
struct boot { int proc_nr,endpoint; };
struct pt { int state; };
struct vmproc {
    int vm_slot,vm_endpoint,vm_flags;
    struct boot *vm_boot;
    struct pt vm_pt;
    vir_bytes vm_boot_heap_floor,vm_boot_heap_limit,vm_boot_heap_brk;
};
static struct vmproc vmproc[4];
static phys_bytes boot_heap_frames[4][SERVICE_HEAP_PAGES];
static size_t boot_heap_used[4];
static struct { vir_bytes user_end; } kernel_boot_info={0x100000};
static int bound=1,writable=1;
static void *owned(struct pt *p) {return bound?p:NULL;}
static int pt_bind(struct pt *p,struct vmproc *v)
{assert(p==&v->vm_pt);return bound?OK:EINVAL;}
static int pt_checkrange(struct pt *p,vir_bytes va,size_t n,int wr)
{
    assert(p==&vmproc[2].vm_pt && (va==0x4000||va==0x5000) && n==4096 && wr);
    return writable?OK:EFAULT;
}
C
awk '/^vm_native_rs_image\(/ {p=1;print "int"} /^rs_heap_inventory\(/ {p=1;print "static int"}
p {print} p&&/^}/ {p=0;n++} END{if(n!=2)exit 1}' minix/servers/vm/arch/x86_64/pagetable.c >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
int main(void)
{
    struct boot boot={2,2};
    struct vmproc *v=&vmproc[2];
    *v=(struct vmproc){2,2,VMF_INUSE,&boot,{PT64_VM_INACTIVE},0x3000,0x4000,0x5001};
    assert(vm_native_rs_image(v));
    bound=0;assert(!vm_native_rs_image(v));bound=1;
    v->vm_pt.state=PT64_VM_SEALED;
    assert(vm_native_rs_image(v));
    struct vmproc other=*v;
    assert(!vm_native_rs_image(&other) && !vm_native_rs_image(NULL));
    v->vm_endpoint++;assert(!vm_native_rs_image(v));v->vm_endpoint--;
    boot.endpoint++;assert(!vm_native_rs_image(v));boot.endpoint--;
    boot.proc_nr++;assert(!vm_native_rs_image(v));boot.proc_nr--;
    v->vm_flags|=VMF_EXITING;assert(!vm_native_rs_image(v));v->vm_flags=VMF_INUSE;
    bound=0;assert(!vm_native_rs_image(v));bound=1;
    struct vm_pt64_user_page pages[4]={{0x3000,0x1000,3},{0x8000,0x2000,1}};
    unsigned char before[sizeof pages];memcpy(before,pages,sizeof pages);
    size_t count=2;
    boot_heap_used[2]=2;
    boot_heap_frames[2][0]=0x9000;
    boot_heap_frames[2][1]=0xa000;
    assert(rs_heap_inventory(v,pages,&count,3)==E2BIG);
    writable=0;assert(rs_heap_inventory(v,pages,&count,4)==EFAULT);writable=1;
    for(unsigned i=0;i<5;i++){
        const phys_bytes bad[]={0,1,0x1000,0x9000,MINIX_AMD64_BOOT_ALLOC_LIMIT};
        boot_heap_frames[2][1]=bad[i];
        assert(rs_heap_inventory(v,pages,&count,4)==EFAULT);
    }
    boot_heap_frames[2][1]=0xa000;
    boot_heap_used[2]=1;assert(rs_heap_inventory(v,pages,&count,4)==EFAULT);
    boot_heap_used[2]=2;
    pages[1].va=0x5000;assert(rs_heap_inventory(v,pages,&count,4)==EFAULT);
    pages[1].va=0x8000;
    assert(count==2&&!memcmp(before,pages,sizeof pages));
    assert(rs_heap_inventory(v,pages,&count,4)==OK&&count==4);
    assert(pages[1].va==0x4000&&pages[1].phys==0x9000&&pages[1].prot==3);
    assert(pages[2].va==0x5000&&pages[2].phys==0xa000&&pages[2].prot==3);
    assert(pages[3].va==0x8000&&pages[3].phys==0x2000&&pages[3].prot==1);
    puts("PASS: static RS image identity, bounded heap merge, overlap refusal and unchanged inventory on failure");
}
C
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
