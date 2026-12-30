#!/bin/sh
# Exercise the exact native service allocator admission with inert VM records.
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
#define RS_PROC_NR 2
#define VM_PROC_NR 8
#define VFS_PROC_NR 5
#define DS_PROC_NR 1
#define MIB_PROC_NR 7
#define MFS_PROC_NR 9
#define PFS_PROC_NR 10
#define VM_PAGE_SIZE 4096
#define MINIX_AMD64_BOOT_ANON_BASE 0x50000000ULL
#define MINIX_AMD64_BOOT_ANON_END  0x51000000ULL
#define PROT_READ 1
#define PROT_WRITE 2
#define PROT_EXEC 4
#define PROT_NONE 0
#define MAP_ANON 1
#define MAP_PRIVATE 2
#define MAP_FIXED 4
#define MAP_PREALLOC 8
#define MAP_THIRDPARTY 16
#define SELF (-1)
#define VR_ANON 1
#define VR_WRITABLE 2
#define VR_BOOT_GUARD 4
#define MF_PREALLOC 1
#define ENOMEM (-12)
#define EFAULT (-14)
#define EINVAL (-22)
#define ENOTSUP (-86)
#define OK 0
typedef uintptr_t vir_bytes;
typedef struct {int m_source; struct {void *addr,*retaddr; int fd,offset,forwhom,prot,flags; size_t len;}m_mmap;}message;
struct vmproc {int vm_pt;};
struct vir_region {vir_bytes vaddr,length; int flags;};
static struct vmproc vmproc[12];
static struct vir_region region;
static int mem_type_anon,calls;
static int vm_checked_round_up(uint64_t n,uint64_t align,uint64_t limit,uint64_t *result)
{
    if(!n || n>limit)return 0;
    *result=((n+align-1)/align)*align;
    return *result<=limit;
}
static struct vir_region *map_page_region(struct vmproc *p,vir_bytes start,vir_bytes end,uint64_t length,int flags,int prealloc,int *type)
{
    assert(p==&vmproc[RS_PROC_NR] && start==MINIX_AMD64_BOOT_ANON_BASE &&
        end==MINIX_AMD64_BOOT_ANON_END && length==2*VM_PAGE_SIZE &&
        flags==(VR_ANON|VR_WRITABLE) && prealloc==MF_PREALLOC && type==&mem_type_anon);
    calls++;
    region=(struct vir_region){start,length,flags};
    return &region;
}
static struct vir_region *map_lookup(struct vmproc *p,vir_bytes addr,void *unused)
{(void)p;(void)addr;(void)unused;assert(0);return NULL;}
static int map_unmap_range(struct vmproc *p,vir_bytes addr,vir_bytes n)
{(void)p;(void)addr;(void)n;assert(0);return EFAULT;}
static int pt_checkrange(int *pt,vir_bytes va,size_t n,int wr)
{(void)pt;(void)va;(void)n;(void)wr;assert(0);return EFAULT;}
C
awk '/^#define MINIX_AMD64_BOOT_ALLOC_SERVICE\(/ {p=1} p{print} p&&!/\\$/ {found=1;exit} END{if(!found)exit 1}' "$root/minix/include/minix/com.h" >> "$tmp/test.c"
awk '/^static int native_service_anon_mmap\(/ {p=1} p{print} p&&/^}/{found=1;exit} END{if(!found)exit 1}' "$root/minix/servers/vm/mmap.c" >> "$tmp/test.c"
cat >>"$tmp/test.c" <<'C'
static message request(void)
{
    message m={0};
    m.m_source=RS_PROC_NR;
    m.m_mmap.fd=-1;m.m_mmap.forwhom=SELF;
    m.m_mmap.prot=PROT_READ|PROT_WRITE;
    m.m_mmap.flags=MAP_ANON|MAP_PRIVATE;
    m.m_mmap.len=VM_PAGE_SIZE+1;
    return m;
}
int main(void)
{
    struct vmproc *rs=&vmproc[RS_PROC_NR];
    message m=request();
    assert(native_service_anon_mmap(rs,&m)==OK && calls==1 &&
        (vir_bytes)m.m_mmap.retaddr==MINIX_AMD64_BOOT_ANON_BASE);
    m=request();m.m_mmap.forwhom=VFS_PROC_NR;
    assert(native_service_anon_mmap(rs,&m)==ENOTSUP);
    m=request();m.m_mmap.flags|=MAP_THIRDPARTY;
    assert(native_service_anon_mmap(rs,&m)==ENOTSUP);
    m=request();assert(native_service_anon_mmap(&vmproc[VFS_PROC_NR],&m)==ENOTSUP);
    m=request();m.m_mmap.prot|=PROT_EXEC;
    assert(native_service_anon_mmap(rs,&m)==ENOTSUP);
    m=request();m.m_mmap.fd=3;
    assert(native_service_anon_mmap(rs,&m)==ENOTSUP);
    m=request();m.m_mmap.flags|=MAP_FIXED;m.m_mmap.addr=(void *)MINIX_AMD64_BOOT_ANON_BASE;
    assert(native_service_anon_mmap(rs,&m)==ENOTSUP);
    m=request();m.m_mmap.flags=MAP_ANON|MAP_PREALLOC;
    assert(native_service_anon_mmap(rs,&m)==ENOTSUP);
    m=request();m.m_mmap.len=1024*VM_PAGE_SIZE+1;
    assert(native_service_anon_mmap(rs,&m)==ENOTSUP);
    assert(calls==1);
    puts("PASS: native RS private eager anonymous allocation, no peer/file/RWX/fixed map");
}
C
${CC:-cc} -std=c17 -Wall -Wextra -Werror "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
