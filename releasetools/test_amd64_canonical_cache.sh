#!/bin/sh
# Actual VM canonical-cache and libsys status entry bodies, with local
# page-table and allocation boundaries. No new public mmap admission.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#define OK 0
#define NO_DEV 0
#define VMC_NO_INODE 0
#define VMSF_ONCE 1
#define PBF_INCACHE 1
#define PBF_NATIVE_CACHE 2
#define CACHE_SANITY 0
#define MINIX_IPC_CONFIG_NATIVE_AMD64 1
#define MAP_NONE UINT64_MAX
#define MAP_FAILED ((void *)-1)
#define PAGE_SIZE 4096
#define VM_PAGE_SIZE 4096
#define VM_MMAPBASE 0x10000
#define VM_MMAPTOP 0x20000
#define MINIX_AMD64_BOOT_ANON_BASE 0x30000
#define MINIX_AMD64_BOOT_ANON_END 0x40000
#define VR_ANON 0x100
#define VR_WRITABLE 1
#define PT64_VM_SEALED 1
#define MFS_PROC_NR 1
#define NR_BOOT_MODULES 2
#define NR_PROCS 4
#define VMF_INUSE 1
#define VMF_EXITING 2
#define SELF (-1)
#define SYS_VMCTL 1
#define VMCTL_AMD64_PIN_MFS_CACHE 2
#define VMCTL_AMD64_UNPIN_MFS_CACHE 3
#define VM_MAPCACHEPAGE 4
#define panic(...) abort()
#define ABS2CLICK(pa) (pa)
#define ex64lo(x) ((uint32_t)(x))
#define ex64hi(x) ((uint32_t)((x)>>32))
#define hash_mix(a,b,c) do {(a)^=(b);(b)^=(c);(c)^=(a);} while(0)
#define hash_final(a,b,c) do {(c)^=(a)^(b);} while(0)
typedef uint64_t u64_t,phys_bytes,vir_bytes;
typedef uint32_t u32_t;
struct phys_region;struct vir_region;struct vmproc;
typedef struct mem_type {int (*ev_unreference)(struct phys_region *);} mem_type_t;
static int unreference_placeholder(struct phys_region *);
static struct mem_type mem_type_anon,mem_type_anon_contig,
    mem_type_cache={unreference_placeholder},mem_type_mappedfile;
#define USE(p,body) do {(void)(p);body} while(0)
struct fdref {dev_t dev;ino_t ino;};
struct phys_block {struct phys_region *firstregion;phys_bytes phys;u32_t refcount;unsigned flags;};
struct phys_region {struct phys_block *ph;struct vir_region *parent;struct mem_type *memtype;struct phys_region *next_ph_list;vir_bytes offset;};
struct vir_region {vir_bytes vaddr,length;unsigned flags;struct vmproc *parent;mem_type_t *def_memtype;struct phys_region *page;
 union {struct phys_block *pb_cache;struct {int inited;struct fdref *fdref;u64_t offset;unsigned clearend;} file;} param;};
struct vmproc {int vm_endpoint,vm_slot,vm_flags;void *vm_boot;struct {int state;} vm_pt;};
static struct vmproc vmproc[NR_PROCS];
typedef struct {int m_source,SVMCTL_WHO,SVMCTL_PARAM;void *SVMCTL_PTROOT_V;phys_bytes SVMCTL_PTROOT;
 struct {dev_t dev;u64_t dev_offset;off_t ino_offset;ino_t ino;unsigned pages,flags;void *block;} m_vmmcp;
 struct {void *addr;} m_vmmcp_reply;} message;
static struct phys_region *candidate;
static struct vir_region *candidate_region;
static struct vir_region mapped_region;
static unsigned pins,unpins,freed,rollbacks,maps,nodes;
static int alloc_fail,map_fail;
static struct cached_page *evict_on_alloc;
void rmcache(struct cached_page *);
void vm_native_mfs_cache_unpin(struct phys_block *);
static int _kernel_call(int type,message *m){
 assert(type==SYS_VMCTL&&m->SVMCTL_PTROOT);
 if(m->SVMCTL_PARAM==VMCTL_AMD64_PIN_MFS_CACHE){assert(m->SVMCTL_WHO==MFS_PROC_NR&&m->SVMCTL_PTROOT_V);++pins;}
 else{assert(m->SVMCTL_PARAM==VMCTL_AMD64_UNPIN_MFS_CACHE&&m->SVMCTL_WHO==SELF);++unpins;}
 return OK;
}
static void free_mem(phys_bytes pa,int pages){assert(pa&&pages==1);++freed;}
static int vm_isokendpt(int ep,int *n){assert(ep==MFS_PROC_NR);*n=ep;return OK;}
static struct vir_region *map_lookup(struct vmproc *p,vir_bytes va,struct phys_region **pr){
 assert(p==&vmproc[MFS_PROC_NR]&&candidate_region->vaddr==va);*pr=candidate;return candidate_region;
}
static struct vir_region *map_page_region(struct vmproc *p,vir_bytes min,vir_bytes max,
    phys_bytes bytes,unsigned flags,int mf,struct mem_type *mt){
 assert(p==&vmproc[MFS_PROC_NR]&&min==MINIX_AMD64_BOOT_ANON_BASE&&max==MINIX_AMD64_BOOT_ANON_END&&
    flags==(VR_ANON|VR_WRITABLE)&&mf==0&&mt==&mem_type_cache);
 mapped_region=(struct vir_region){.vaddr=min,.length=bytes};return &mapped_region;
}
static void release_placeholder(struct vir_region *r);
static int map_unmap_region(struct vmproc *p,struct vir_region *r,vir_bytes off,vir_bytes bytes){
 assert(p==&vmproc[MFS_PROC_NR]&&r==&mapped_region&&off==0&&bytes==r->length);release_placeholder(r);++rollbacks;return OK;
}
static int map_pf(struct vmproc *p,struct vir_region *r,vir_bytes off,int wr,void *cb,void *st,int n,int *io){
 assert(p==&vmproc[MFS_PROC_NR]&&r==&mapped_region&&!off&&wr==1&&!cb&&!st&&!n&&io&&r->param.pb_cache);
 if(map_fail){r->param.pb_cache=NULL;return ENOMEM;}
 release_placeholder(r);++maps;r->param.pb_cache=NULL;return OK;
}
C
cat minix/servers/vm/cache.h >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static void *node_alloc(size_t bytes){
 if(alloc_fail)return NULL;
 if(evict_on_alloc){struct cached_page *cp=evict_on_alloc;evict_on_alloc=NULL;rmcache(cp);}
 void *p=calloc(1,bytes);assert(p);++nodes;return p;
}
static void node_free(struct cached_page *p){assert(p&&nodes);--nodes;free(p);}
static void block_free(struct phys_block *p){assert(!p->refcount);if(p->phys==MAP_NONE){assert(nodes);--nodes;free(p);}}
static void region_free(struct phys_region *p){assert(nodes);--nodes;free(p);}
static void physblock_set(struct vir_region *r,vir_bytes off,struct phys_region *p){assert(!off);r->page=p;}
static int unreference_placeholder(struct phys_region *p){assert(p->ph->phys==MAP_NONE && !p->ph->refcount);return OK;}
#define SLABALLOC(x) ((x)=node_alloc(sizeof(*(x))))
#define SLABFREE(x) _Generic((x),struct cached_page*:node_free,struct phys_block*:block_free,struct phys_region*:region_free)(x)
C
# Use real ownership primitives for the temporary metadata; the mock
# page-table boundary does not publish cache leaves in this fixture.
sed -n '/^struct[[:space:]]*phys_block \*pb_new(/,/^\/\* Copy and initialize an independent candidate/p' minix/servers/vm/pb.c | sed '$d' >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static void release_placeholder(struct vir_region *r){
 if(r->page){struct phys_region *pr=r->page;assert(pr->ph->phys==MAP_NONE);pb_unreferenced(r,pr,1);region_free(pr);}
}
C
sed -n '/^static inline int pb_mapping_refs_match(/,/^}/p; /^static inline int pb_cache_only(/,/^}/p; /^static inline int pb_exclusive_mapping(/,/^}/p' minix/servers/vm/region.h >> "$work/test.c"
sed -n '/^#define HASHSIZE/,/^int cache_freepages(/p' minix/servers/vm/cache.c | sed '$d' >> "$work/test.c"
sed -n '/^static int native_mfs_cache_pin(/,/^}/p; /^void vm_native_mfs_cache_unpin(/,/^}/p; /^static int native_mfs_cache_reusable(/,/^}/p; /^static int native_mfs_cache_reattachable(/,/^}/p' minix/servers/vm/mem_cache.c >> "$work/test.c"
printf 'int\n' >> "$work/test.c"
sed -n '/^do_mapcache(/,/^}/p' minix/servers/vm/mem_cache.c >> "$work/test.c"
printf 'int\n' >> "$work/test.c"
sed -n '/^do_setcache(/,/^}/p' minix/servers/vm/mem_cache.c >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static int vm_cachecall(message *m,int call,void *addr,dev_t dev,off_t dev_offset,ino_t ino,off_t ino_offset,u32_t *flags,int blocksize,int setflags)
{
 (void)addr;(void)flags;assert(call==VM_MAPCACHEPAGE&&blocksize==PAGE_SIZE&&!setflags);
 *m=(message){.m_source=MFS_PROC_NR,.m_vmmcp={.dev=dev,.dev_offset=dev_offset,.ino=ino,.ino_offset=ino_offset,.pages=1}};
 return do_mapcache(m);
}
C
sed -n '/^int vm_map_cacheblock_status(/,/^}/p' minix/lib/libsys/vm_cache.c >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static int publish(struct phys_region *pr,struct vir_region *r,ino_t ino){
 candidate=pr;candidate_region=r;
 message req={.m_source=MFS_PROC_NR,.m_vmmcp={.dev=1,.dev_offset=0,.ino_offset=0,.ino=ino,.pages=1,.block=(void *)r->vaddr}};
 return do_setcache(&req);
}
static int map_status(ino_t ino,void **result){
 return vm_map_cacheblock_status(1,0,ino,0,NULL,PAGE_SIZE,result);
}
static struct cached_page *canonical(void){return find_cached_page_bydev(1,0,VMC_NO_INODE,0,0);}
static void run(void){
 pins=unpins=freed=rollbacks=maps=nodes=0;alloc_fail=map_fail=0;evict_on_alloc=NULL;
 vmproc[MFS_PROC_NR]=(struct vmproc){.vm_endpoint=MFS_PROC_NR,.vm_pt={PT64_VM_SEALED}};
 vmproc[2]=(struct vmproc){.vm_endpoint=12,.vm_slot=2,.vm_flags=VMF_INUSE,.vm_pt={PT64_VM_SEALED}};
 struct phys_block old={.phys=0x1000,.refcount=1},newer={.phys=0x2000,.refcount=1},last={.phys=0x3000,.refcount=1};
 struct vir_region a={.vaddr=0x31000,.length=PAGE_SIZE},b={.vaddr=0x32000,.length=PAGE_SIZE},c={.vaddr=0x33000,.length=PAGE_SIZE};
 struct phys_region pa={.ph=&old,.parent=&a,.memtype=&mem_type_anon},pb={.ph=&newer,.parent=&b,.memtype=&mem_type_anon},pc={.ph=&last,.parent=&c,.memtype=&mem_type_anon};
 old.firstregion=&pa;newer.firstregion=&pb;last.firstregion=&pc;
 assert(publish(&pa,&a,7)==OK&&canonical()->page==&old&&canonical()->ino==7&&pins==1&&nodes==1);
 old.firstregion=NULL;--old.refcount;
 void *mapped=NULL;
 assert(map_status(7,&mapped)==OK&&mapped==(void *)MINIX_AMD64_BOOT_ANON_BASE&&maps==1);
 alloc_fail=1;
 assert(publish(&pb,&b,8)==ENOMEM&&canonical()->page==&old&&canonical()->ino==7&&nodes==1&&freed==0&&
        newer.refcount==1&&!newer.flags&&pb.memtype==&mem_type_anon&&pins==2&&unpins==1);
 alloc_fail=0;
 assert(publish(&pb,&b,8)==OK&&canonical()->page==&newer&&canonical()->ino==8&&nodes==1&&freed==1);
 unsigned before=pins;
 assert(publish(&pb,&b,8)==OK&&pins==before&&canonical()->page==&newer);
 /* A live ordinary file reader keeps the canonical backing. The local
  * filesystem buffer is no longer present but its cache pin remains. */
 struct fdref fd={.dev=1,.ino=8};
 struct vir_region view={.vaddr=0x52000000,.length=PAGE_SIZE,.parent=&vmproc[2],
     .def_memtype=&mem_type_mappedfile,.param.file={1,&fd,0,0}};
 struct phys_region reader={.ph=&newer,.parent=&view,.memtype=&mem_type_mappedfile};
 pb.next_ph_list=&reader;++newer.refcount;
 before=pins;
 assert(publish(&pb,&b,8)==OK&&pins==before&&canonical()->ino==8);
 assert(publish(&pb,&b,9)==EBUSY&&canonical()->ino==8&&pins==before);
 newer.firstregion=&reader;pb.next_ph_list=NULL;--newer.refcount;
 assert(map_status(9,&mapped)==EBUSY&&mapped==MAP_FAILED&&rollbacks==1&&canonical()->ino==8);
 assert(map_status(VMC_NO_INODE,&mapped)==EBUSY&&mapped==MAP_FAILED&&rollbacks==2);
 alloc_fail=1;
 assert(map_status(8,&mapped)==ENOMEM&&mapped==MAP_FAILED&&rollbacks==3&&
        canonical()->page==&newer&&newer.refcount==2&&nodes==1);
 alloc_fail=0;
 map_fail=1;
 assert(map_status(8,&mapped)==EBUSY&&mapped==MAP_FAILED&&rollbacks==4&&canonical()->page==&newer);
 map_fail=0;
 assert(map_status(8,&mapped)==OK&&mapped==(void *)MINIX_AMD64_BOOT_ANON_BASE&&maps==2&&canonical()->page==&newer);
 assert(publish(&pc,&c,9)==EBUSY&&canonical()->page==&newer&&canonical()->ino==8&&nodes==1&&
        last.refcount==1&&!last.flags&&pc.memtype==&mem_type_anon);
 newer.firstregion=NULL;--newer.refcount;evict_on_alloc=canonical();
 assert(publish(&pc,&c,9)==OK&&canonical()->page==&last&&canonical()->ino==9&&nodes==1&&freed==2);
 assert(find_cached_page_byino(1,9,0,0)==canonical()&&find_cached_page_byino(1,8,0,0)==NULL);
 last.firstregion=NULL;--last.refcount;rmcache(canonical());
 assert(!canonical()&&!nodes&&freed==3&&pins==unpins);
}
int main(void){for(unsigned i=0;i<32;i++)run();puts("PASS: native canonical cache replacement, exact reader-held reattachment, retry and allocator eviction (32 lifecycles)");}
C
for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
    ${CC:-cc} -std=gnu99 -Wall -Wextra -Werror $flags "$work/test.c" -o "$work/test"
    "$work/test"
done
