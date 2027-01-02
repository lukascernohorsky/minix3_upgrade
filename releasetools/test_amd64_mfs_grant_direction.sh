#!/bin/sh
# Exercise the exact native MFS grant direction policy with inert data.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM
cat >"$tmp/test.c" <<'C'
#include <assert.h>
#include <stdio.h>
#include <stdint.h>
#include <errno.h>
typedef uint64_t vir_bytes;
#define OK 0
#define VM_MAPCACHEPAGE 31
#define VM_SETCACHEPAGE 32
#define VM_FORGETCACHEPAGE 33
#define VM_MMAP 34
#define VM_MUNMAP 35
#define MAP_PREALLOC 1
#define MAP_ANON 2
#define PROT_READ 1
#define PROT_WRITE 2
#define MINIX_AMD64_BOOT_ANON_BASE UINT64_C(0x50000000)
#define MINIX_AMD64_BOOT_ANON_END UINT64_C(0x51000000)
#define AMD64_BOOTSTRAP_PAGE_SIZE 4096
typedef struct {
    int m_type;
    struct { void *addr; int fd, flags, prot; uint64_t offset, len; } m_mmap;
} message;
#define VMUM_ADDR m_mmap.addr
#define VMUM_LEN m_mmap.len
#define VMSF_ONCE 1
#define PBF_INCACHE 1
#define PBF_NATIVE_CACHE 2
#define MAP_NONE UINT64_MAX
typedef uint32_t u32_t;
struct phys_block { uint64_t phys; u32_t refcount; int flags; void *firstregion; };
struct cached_page { int flags; struct phys_block *page; };
enum {REQ_READ=1,REQ_WRITE,REQ_STAT,REQ_RDLINK,REQ_GETDENTS};
enum {VFS_READ=10,VFS_WRITE,VFS_STAT,VFS_LSTAT,VFS_FSTAT,VFS_READLINK,VFS_GETDENTS};
C
awk '/^boot_mfs_grant_direction\(/ {p=1;print "static int"} p{print} p&&/^}/{found=1;exit} END{if(!found)exit 1}' "$root/minix/kernel/arch/x86_64/boot_copy.c" >> "$tmp/test.c"
awk '/^boot_mfs_nested_vm_request\(/ {p=1;print "static int"} p{print} p&&/^}/{found=1;exit} END{if(!found)exit 1}' "$root/minix/kernel/arch/x86_64/boot_copy.c" >> "$tmp/test.c"
awk '/^boot_mfs_nested_vm_reply\(/ {p=1;print "static int"} p{print} p&&/^}/{found=1;exit} END{if(!found)exit 1}' "$root/minix/kernel/arch/x86_64/boot_copy.c" >> "$tmp/test.c"
awk '/^static inline int pb_mapping_refs_match\(/ {p=1} p{print} p&&/^}/{found=1;p=0} END{if(!found)exit 1}' "$root/minix/servers/vm/region.h" >> "$tmp/test.c"
awk '/^static inline int pb_cache_only\(/ {p=1} p{print} p&&/^}/{found=1;p=0} END{if(!found)exit 1}' "$root/minix/servers/vm/region.h" >> "$tmp/test.c"
awk '/^static int native_mfs_cache_reusable\(/ {p=1} p{print} p&&/^}/{found=1;exit} END{if(!found)exit 1}' "$root/minix/servers/vm/mem_cache.c" >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
int main(void)
{
    assert(boot_mfs_grant_direction(REQ_WRITE,VFS_WRITE,1,0));
    assert(!boot_mfs_grant_direction(REQ_WRITE,VFS_WRITE,0,0));
    assert(!boot_mfs_grant_direction(REQ_WRITE,VFS_READ,1,0));
    assert(!boot_mfs_grant_direction(REQ_WRITE,VFS_WRITE,1,1));
    assert(!boot_mfs_grant_direction(REQ_READ,VFS_WRITE,1,0));
    assert(!boot_mfs_grant_direction(REQ_READ,VFS_READ,1,0));
    assert(boot_mfs_grant_direction(REQ_READ,VFS_READ,0,0));
    assert(boot_mfs_grant_direction(REQ_READ,VFS_READ,0,1));
    assert(boot_mfs_grant_direction(REQ_STAT,VFS_FSTAT,0,1));
    assert(boot_mfs_grant_direction(REQ_STAT,VFS_STAT,0,0));
    assert(boot_mfs_grant_direction(REQ_STAT,VFS_LSTAT,0,0));
    assert(boot_mfs_grant_direction(REQ_RDLINK,VFS_READLINK,0,0));
    assert(boot_mfs_grant_direction(REQ_GETDENTS,VFS_GETDENTS,0,0));
    for (int op=REQ_STAT;op<=REQ_GETDENTS;++op)
        assert(!boot_mfs_grant_direction(op,VFS_WRITE,1,0));
    assert(!boot_mfs_grant_direction(999,VFS_WRITE,1,0));
    assert(!boot_mfs_grant_direction(999,VFS_READ,0,0));
    message m={0};
    m.m_type=VM_MUNMAP;
    m.VMUM_ADDR=(void *)(uintptr_t)MINIX_AMD64_BOOT_ANON_BASE;
    m.VMUM_LEN=4096;
    assert(boot_mfs_nested_vm_request(&m));
    m.VMUM_LEN=0;
    assert(!boot_mfs_nested_vm_request(&m));
    m.VMUM_LEN=8192;
    m.VMUM_ADDR=(void *)(uintptr_t)(MINIX_AMD64_BOOT_ANON_END-4096);
    assert(!boot_mfs_nested_vm_request(&m));
    m.VMUM_ADDR=(void *)(uintptr_t)(MINIX_AMD64_BOOT_ANON_BASE+1);
    assert(!boot_mfs_nested_vm_request(&m));
    m.VMUM_ADDR=(void *)(uintptr_t)0x40000000;
    assert(!boot_mfs_nested_vm_request(&m));
    m.m_type=VM_MMAP;
    m.m_mmap.addr=NULL; m.m_mmap.fd=-1; m.m_mmap.offset=0;
    m.m_mmap.flags=MAP_ANON|MAP_PREALLOC;
    m.m_mmap.prot=PROT_READ|PROT_WRITE;
    assert(boot_mfs_nested_vm_request(&m));
    m.m_mmap.fd=5;
    assert(!boot_mfs_nested_vm_request(&m));
    m.m_type=VM_FORGETCACHEPAGE;
    assert(boot_mfs_nested_vm_request(&m));
    m.m_type=999;
    assert(!boot_mfs_nested_vm_request(&m));
    assert(boot_mfs_nested_vm_reply(VM_MUNMAP,OK));
    assert(!boot_mfs_nested_vm_reply(VM_MUNMAP,EINVAL));
    assert(boot_mfs_nested_vm_reply(VM_MAPCACHEPAGE,ENOENT));
    assert(boot_mfs_nested_vm_reply(VM_MMAP,ENOMEM));
    assert(!boot_mfs_nested_vm_reply(VM_MAPCACHEPAGE,EPERM));
    struct phys_block block={.phys=4096,.refcount=1,.flags=PBF_INCACHE|PBF_NATIVE_CACHE};
    struct cached_page cache={.page=&block};
    assert(native_mfs_cache_reusable(&cache));
    assert(!native_mfs_cache_reusable(NULL));
    block.flags=0;
    assert(!native_mfs_cache_reusable(&cache));
    block.flags=PBF_INCACHE;
    assert(!native_mfs_cache_reusable(&cache));
    block.flags=PBF_INCACHE|PBF_NATIVE_CACHE;
    cache.flags=VMSF_ONCE;
    assert(!native_mfs_cache_reusable(&cache));
    cache.flags=0; block.refcount=2;
    assert(!native_mfs_cache_reusable(&cache));
    block.refcount=1; block.firstregion=&block;
    assert(!native_mfs_cache_reusable(&cache));
    block.firstregion=NULL; block.phys=MAP_NONE;
    assert(!native_mfs_cache_reusable(&cache));
    puts("PASS: native root MFS grant direction, scoped nested cache recycling and sole cache-frame reuse");
}
C
${CC:-cc} -std=c17 -Wall -Wextra -Werror "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
