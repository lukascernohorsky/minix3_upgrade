#!/bin/sh
# Actual metadata census and ordinary release function bodies; no kernel
# interaction or native file-mapping admission. Host fixture only.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <stddef.h>
#include <string.h>
#define VMF_INUSE 1
#define NR_BOOT_MODULES 2
#define NR_PROCS 4
#define VMP_NR 5
#define VM_PAGE_SIZE 4096
#define PBF_INCACHE 1
#define OK 0
#define USE(obj, code) do { code } while(0)
#define MYASSERT(c) assert(c)
#define SLABFREE(p) ((void)(p))
#define panic(...) abort()
typedef unsigned long vir_bytes;
typedef uint32_t u32_t;
struct vmproc; struct phys_region; struct vir_region;
struct vfs_request_node {int token;};
struct fdref {struct fdref *next; int fd,refcount,counting; unsigned ino,dev; struct vfs_request_node *close_request;};
struct mem_type {int (*ev_sanitycheck)(struct phys_region *,const char *,int);int (*ev_unreference)(struct phys_region *);};
struct phys_block {u32_t refcount,seencount; unsigned flags; struct phys_region *firstregion;};
struct phys_region {struct phys_block *ph;struct vir_region *parent;struct phys_region *next_ph_list;vir_bytes offset;struct mem_type *memtype;};
typedef struct {struct vir_region *root;} region_avl;
typedef struct {struct vir_region *current;} region_iter;
struct vmproc {int vm_slot,vm_flags,vm_endpoint,vm_total; void *vm_boot; region_avl vm_regions_avl;};
struct vir_region {struct vmproc *parent;struct vir_region *higher;vir_bytes vaddr,length;struct phys_region *physblocks[2];struct mem_type *def_memtype;struct {struct {int inited;struct fdref *fdref;} file;} param;};
static struct vmproc vmproc[VMP_NR];
static struct retired_exec_slot {struct vmproc image;int valid;} retired_execs[NR_PROCS];
static struct fdref *fdrefs;
static unsigned close_calls,free_calls,leaf_checks,unique_checks;
static void util_stacktrace(void){abort();}
static int slabsane_f(const char *file,int line,const void *ptr,size_t n){(void)file;(void)line;(void)n;return ptr!=NULL;}
static void region_start_iter_least(region_avl *tree,region_iter *it){it->current=tree->root;}
static struct vir_region *region_get_iter(region_iter *it){return it->current;}
static void region_incr_iter(region_iter *it){it->current=it->current->higher;}
static struct vir_region *getnextvr(struct vir_region *r){return r->higher;}
static struct phys_region *physblock_get(struct vir_region *r,vir_bytes off){assert(off/VM_PAGE_SIZE<2);return r->physblocks[off/VM_PAGE_SIZE];}
static void physblock_set(struct vir_region *r,vir_bytes off,struct phys_region *pr){assert(!pr && r->physblocks[off/VM_PAGE_SIZE]);r->physblocks[off/VM_PAGE_SIZE]=NULL;r->parent->vm_total-=VM_PAGE_SIZE;}
static void map_printmap(struct vmproc *v){(void)v;abort();}
static int map_sanitycheck_pt(struct vmproc *v,struct vir_region *r,struct phys_region *pr){(void)pr;assert(v==&vmproc[2] && r->parent==v);++leaf_checks;return OK;}
static int page_check(struct phys_region *pr,const char *file,int line){(void)pr;(void)file;(void)line;++unique_checks;return OK;}
static int page_free(struct phys_region *pr){assert(pr->ph->refcount==0);++free_calls;return OK;}
static struct mem_type mem_type_mappedfile={page_check,page_free};
static void vfs_close_reserved(struct vfs_request_node *n,int fd,int ep){assert(n && fd==7 && ep==42);++close_calls;}
C
printf 'const struct vmproc *\n' >> "$work/test.c"
sed -n '/^pt_native_retired_metadata_at(/,/^}/p' minix/servers/vm/arch/x86_64/pagetable.c >> "$work/test.c"
sed -n '/^size_t vm_metadata_image_count(/,/^}/p; /^const struct vmproc \*vm_metadata_image_at(/,/^}/p' minix/servers/vm/region.c | sed 's/^#if defined(__x86_64__) \&\& defined(__LP64__)$/#if 1/' >> "$work/test.c"
sed -n '/^static inline int pb_mapping_refs_match(/,/^}/p' minix/servers/vm/region.h >> "$work/test.c"
sed -n '/^void map_sanitycheck(/,/^}/p' minix/servers/vm/region.c >> "$work/test.c"
sed -n '/^void fdref_sanitycheck(/,/^}/p; /^void fdref_deref(/,/^}/p' minix/servers/vm/fdref.c >> "$work/test.c"
sed -n '/^void pb_unreferenced(/,/^}/p' minix/servers/vm/pb.c >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static void census(unsigned expect_leaf,unsigned expect_unique,struct fdref *fd,unsigned refs,struct phys_block *pb,unsigned mappings){
 leaf_checks=unique_checks=0;
 fdref_sanitycheck();
 map_sanitycheck(__FILE__,__LINE__);
 assert(leaf_checks==expect_leaf && unique_checks==expect_unique);
 assert((refs==0 ? fdrefs==NULL : fd->counting==(int)refs));
 assert(pb_mapping_refs_match(pb,mappings));
}
static void run(int retire_first,int cache){
 memset(vmproc,0,sizeof(vmproc));memset(retired_execs,0,sizeof(retired_execs));
 close_calls=free_calls=0;
 struct vmproc *live=&vmproc[2],*old=&retired_execs[2].image;
 *live=(struct vmproc){.vm_slot=2,.vm_flags=VMF_INUSE,.vm_endpoint=42,.vm_total=VM_PAGE_SIZE};
 *old=*live;
 struct vfs_request_node request={1};
 struct fdref fd={.fd=7,.refcount=2,.ino=8,.dev=9,.close_request=&request};
 fdrefs=&fd;
 struct phys_block pb={.refcount=2+(unsigned)cache,.flags=cache ? PBF_INCACHE : 0};
 struct vir_region a={.parent=live,.vaddr=0x1000,.length=2*VM_PAGE_SIZE,.def_memtype=&mem_type_mappedfile,.param.file={1,&fd}};
 struct vir_region b=a;b.parent=old;
 struct phys_region pa={.ph=&pb,.parent=&a,.offset=0,.memtype=&mem_type_mappedfile};
 struct phys_region pr={.ph=&pb,.parent=&b,.offset=0,.memtype=&mem_type_mappedfile};
 pa.next_ph_list=&pr;pb.firstregion=&pa;a.physblocks[0]=&pa;b.physblocks[0]=&pr;
 live->vm_regions_avl.root=&a;old->vm_regions_avl.root=&b;
 assert(pt_native_retired_metadata_at(2)==NULL);
 retired_execs[2].valid=1;
 assert(pt_native_retired_metadata_at(2)==old);
 census(1,1,&fd,2,&pb,2);
 struct vir_region *first=retire_first?&b:&a,*last=retire_first?&a:&b;
 struct phys_region *fp=first->physblocks[0],*lp=last->physblocks[0];
 /* map_free_proc removes only the region currently being destroyed; the
  * valid old image remains visible until every region is detached. */
 first->parent->vm_regions_avl.root=NULL;
 pb_unreferenced(first,fp,1);fdref_deref(first);
 assert(close_calls==0 && free_calls==0 && first->parent->vm_total==0);
 census(retire_first?1:0,1,&fd,1,&pb,1);
 last->parent->vm_regions_avl.root=NULL;pb_unreferenced(last,lp,1);fdref_deref(last);
 assert(close_calls==1 && free_calls==(unsigned)!cache && last->parent->vm_total==0);
 census(0,0,&fd,0,&pb,0);
 retired_execs[2].valid=0;assert(pt_native_retired_metadata_at(2)==NULL);
}
int main(void){for(int i=0;i<32;i++)for(int order=0;order<2;order++)for(int cache=0;cache<2;cache++)run(order,cache);puts("PASS: 128 ordinary metadata census lifecycles");}
C
for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
    ${CC:-cc} -std=gnu99 -Wall -Wextra -Werror $flags "$work/test.c" -o "$work/test"
    "$work/test"
done
