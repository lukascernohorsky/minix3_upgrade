#!/bin/sh
# Exercise the exact native VM file-leaf preflight, using ordinary file/cache
# lifetime fixtures and an inert kernel-verification callback. No host page
# tables, privileged operations or live guest are accessed.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
typedef uint64_t vir_bytes,phys_bytes,u64_t;
typedef int endpoint_t;
#define VM_PAGE_SIZE UINT64_C(4096)
#define NO_DEV 0
#define VMC_NO_INODE 0
#define VR_WRITABLE 1
#define PBF_INCACHE 1
#define PBF_NATIVE_CACHE 2
#define VMSF_ONCE 1
#define MAP_NONE UINT64_MAX
#define OK 0
#define SYS_VMCTL 1
#define VMCTL_AMD64_VERIFY_USER_CACHE 2
struct vmproc {int vm_pt;};
static struct vmproc process;
static int mem_type_mappedfile,mem_type_anon;
struct fdref {int fd,refcount;void *close_request;unsigned dev,ino;};
struct phys_block {unsigned flags,refcount;phys_bytes phys;};
struct vir_region;
struct phys_region {struct vir_region *parent;vir_bytes offset;int *memtype;struct phys_block *ph;};
struct vir_region {struct vmproc *parent;int *def_memtype;unsigned flags;vir_bytes vaddr,length;
    struct {struct {struct fdref *fdref;unsigned inited,shared,clearend;u64_t offset;} file;} param;};
struct cached_page {struct phys_block *page;unsigned flags;};
static struct fdref file={7,1,&process,1,9};
static struct phys_block shared={PBF_INCACHE|PBF_NATIVE_CACHE,2,0x10000}, private={0,1,0x20000};
static struct vir_region region;
static struct phys_region p0,p2;
static struct cached_page cache={&shared,0};
static int cache_live,verifies,hole_checks,verify_result;
static struct cached_page *find_cached_page_byino(unsigned dev,unsigned ino,u64_t off,int touch)
{assert(dev==file.dev && ino==file.ino && off==region.param.file.offset && !touch);return cache_live?&cache:NULL;}
static struct vir_region *map_lookup(struct vmproc *vmp,vir_bytes addr,struct phys_region **pr)
{assert(vmp==&process && addr>=region.vaddr && addr-region.vaddr<region.length);
 *pr=addr==region.vaddr?&p0:addr==region.vaddr+2*VM_PAGE_SIZE?&p2:NULL;return &region;}
static int pt_checkrange(int *pt,vir_bytes addr,size_t size,int write)
{assert(pt==&process.vm_pt && addr==region.vaddr+VM_PAGE_SIZE && size==VM_PAGE_SIZE && !write);++hole_checks;return EFAULT;}
static int pb_exclusive_mapping(const struct phys_region *pr)
{return pr->ph==&private && private.refcount==1;}
typedef struct {endpoint_t SVMCTL_WHO;int SVMCTL_PARAM;void *SVMCTL_PTROOT_V;phys_bytes SVMCTL_PTROOT;int SVMCTL_VALUE;} message;
static int _kernel_call(int call,message *m)
{assert(call==SYS_VMCTL && m->SVMCTL_WHO==10 && m->SVMCTL_PARAM==VMCTL_AMD64_VERIFY_USER_CACHE);
 assert(m->SVMCTL_PTROOT_V==(void *)(uintptr_t)region.vaddr && m->SVMCTL_PTROOT==shared.phys && m->SVMCTL_VALUE==1);
 ++verifies;return verify_result;}
C
awk '/^static int native_file_leaf_metadata\(/ {p=1;n++} /^int$/ && p {p=0} p{print} END{if(n!=1)exit 1}' \
    minix/servers/vm/arch/x86_64/pagetable.c >> "$work/test.c"
cat >> "$work/test.c" <<'C'
int main(void)
{
    for (unsigned i=0;i<32;i++) {
        region=(struct vir_region){.parent=&process,.def_memtype=&mem_type_mappedfile,.flags=VR_WRITABLE,
            .vaddr=0x50000000,.length=3*VM_PAGE_SIZE,.param.file={&file,1,0,0,4*VM_PAGE_SIZE}};
        p0=(struct phys_region){&region,0,&mem_type_mappedfile,&shared};
        p2=(struct phys_region){&region,2*VM_PAGE_SIZE,&mem_type_anon,&private};
        verifies=hole_checks=0;verify_result=OK;cache_live=1;cache.flags=0;
        shared.flags=PBF_INCACHE|PBF_NATIVE_CACHE;
        assert(native_file_leaf_metadata(&process,&region,region.vaddr)==OK);
        assert(native_file_cache_source(&region,&p0)==OK);
        /* Ordinary cache retirement does not retire preexisting readers. */
        cache_live=0;shared.flags=0;
        assert(native_file_cache_source(&region,&p0)==ENOTSUP);
        assert(native_file_unmap_preflight(&process,10,region.vaddr,region.length)==OK);
        assert(verifies==1 && hole_checks==1 && shared.refcount==2 && private.refcount==1);
        verifies=hole_checks=0;verify_result=EIO;
        assert(native_file_unmap_preflight(&process,10,region.vaddr,region.length)==EIO);
        assert(verifies==1 && !hole_checks && shared.refcount==2 && private.refcount==1);
        /* A separate read-only shared mapping has the same source identity. */
        region.flags=0;region.param.file.shared=1;
        region.length=VM_PAGE_SIZE;cache_live=1;shared.flags=PBF_INCACHE|PBF_NATIVE_CACHE;
        assert(native_file_leaf_metadata(&process,&region,region.vaddr)==OK);
        assert(native_file_cache_source(&region,&p0)==OK);
        verify_result=OK;verifies=hole_checks=0;
        assert(native_file_unmap_preflight(&process,10,region.vaddr,region.length)==OK);
        assert(verifies==1 && !hole_checks);
    }
    puts("PASS: native file publication source and borrowed-leaf retirement preflight (32 ordinary lifecycles)");
    return 0;
}
C
for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
    "${CC:-cc}" -std=c17 -Wall -Wextra -Werror -O2 $flags "$work/test.c" -o "$work/test"
    "$work/test"
done

# Independent kernel projection of an ordinary mixed parent root. This
# fixture provides inert frame roles, not a way to invoke a real kernel.
cat > "$work/fork.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#define PAGE UINT64_C(4096)
#define LIMIT UINT64_C(0x100000)
#define NR_BOOT_MODULES 2
#define PT64_BOOT_BIND_PAGES 16
#define AMD64_ROOT_USER 1u
#define MINIX_AMD64_USER_ANON_BASE UINT64_C(0x52000000)
#define MINIX_AMD64_USER_ANON_END UINT64_C(0x53000000)
#define OK 0
struct proc {int p_nr;};
struct amd64_kernel_user_leaf {uint64_t va,phys;unsigned prot;};
static struct {unsigned readers[256],owned[256],cached[256];} frame_roles;
static unsigned amd64_frame_readers(void *unused,uint64_t bit){(void)unused;return frame_roles.readers[bit];}
static int amd64_frame_mapped(void *unused,uint64_t bit){(void)unused;return frame_roles.owned[bit];}
static int amd64_frame_cached(void *unused,uint64_t bit){(void)unused;return frame_roles.cached[bit];}
C
sed -n '/^static int native_fork_parent_copy_plan(/,/^}/p' minix/kernel/arch/x86_64/boot_vm.c >> "$work/fork.c"
cat >> "$work/fork.c" <<'C'
int main(void)
{
    const struct amd64_kernel_user_leaf leaves[]={
        {0x400000,0x10000,5}, {0x52000000,0x20000,3},
        {0x52001000,0x30000,1}, {0x52002000,0x40000,3},
        {0x52003000,0x30000,1}
    };
    struct proc parent={2};
    frame_roles.owned[0x10]=frame_roles.owned[0x20]=frame_roles.owned[0x40]=1;
    frame_roles.readers[0x30]=2;frame_roles.cached[0x30]=1;
    for (unsigned i=0;i<32;++i) {
        size_t indices[PT64_BOOT_BIND_PAGES],owned=0;
        assert(native_fork_parent_copy_plan(&parent,leaves,5,indices,&owned)==OK);
        assert(owned==3 && indices[0]==0 && indices[1]==1 && indices[2]==3);
    }
    puts("PASS: kernel independently keeps all owned fork leaves and omits only borrowed file readers (32 lifecycles)");
    return 0;
}
C
for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
    "${CC:-cc}" -std=c17 -Wall -Wextra -Werror -O2 $flags "$work/fork.c" -o "$work/fork"
    "$work/fork"
done
