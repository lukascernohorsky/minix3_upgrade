#!/bin/sh
# Actual detached rollback, using inert page/accounting records only.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#define PT64_BOOT_BIND_PAGES 1024
#define VM_PAGE_SIZE 4096
#define MAP_NONE 0
#define WMF_OVERWRITE 1
#define VM_PT64_OK 0
#define OK 0
struct pt64_vm_boot_page { uintptr_t va, phys; unsigned prot; };
struct vm_pt64_mapping { uintptr_t phys; unsigned prot; };
typedef struct { int pt_tree; } pt_t;
static pt_t image;
static struct pt64_vm_boot_page records[3];
static unsigned live[3], examined[3], count, released, destroyed;
static int owned(pt_t *p) { return p==&image && !destroyed; }
static void panic(const char *msg) { (void)msg; abort(); }
static int vm_pt64_lookup(int *tree, uintptr_t va, struct vm_pt64_mapping *leaf)
{
 assert(tree==&image.pt_tree);
 for(unsigned i=0;i<count;++i) {
  if(live[i] && records[i].va==va) {
   leaf->phys=records[i].phys; leaf->prot=records[i].prot;
   ++examined[i]; return VM_PT64_OK;
  }
 }
 return 1;
}
static int pt_writemap(void *v, pt_t *p, uintptr_t va, uintptr_t pa,
 size_t n, unsigned flags, unsigned mode)
{
 assert(!v && p==&image && !pa && n==VM_PAGE_SIZE && !flags && mode==WMF_OVERWRITE);
 /* On valid ordinary rollback, every record must already have been
  * examined before the first release. */
 for(unsigned i=0;i<count;++i) assert(examined[i]);
 for(unsigned i=0;i<count;++i) if(live[i] && records[i].va==va) {
  live[i]=0; return OK;
 }
 abort();
}
static void free_mem(uintptr_t page, unsigned n)
{
 assert(n==1 && released<count);
 assert(page==records[count-released-1].phys/VM_PAGE_SIZE);
 ++released;
}
static void pt_free(pt_t *p) {
 assert(p==&image && released==count && !destroyed);
 for(unsigned i=0;i<count;++i) assert(!live[i]);
 ++destroyed;
}
C
awk '/^pt_discard_boot_clone\(/ {print "void";p=1;n++} p{print} p&&/^}/{exit} END{if(n!=1)exit 1}' "$root/minix/servers/vm/arch/x86_64/pagetable.c" >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
int main(void)
{
 for(unsigned n=0;n<=3;++n) {
  struct pt64_vm_boot_page pages[3]={{0}};
  count=n; released=destroyed=0;
  memset(examined,0,sizeof(examined)); memset(live,0,sizeof(live));
  for(unsigned i=0;i<count;++i) {
   records[i]=(struct pt64_vm_boot_page){(i+1)*4096,(i+8)*4096,1+i};
   pages[i]=records[i]; live[i]=1;
  }
  pt_discard_boot_clone(&image,pages,count);
  assert(destroyed==1 && released==count);
  for(unsigned i=0;i<count;++i)
   assert(!pages[i].va && !pages[i].phys && !pages[i].prot);
 }
 puts("PASS: actual detached rollback checks entire ordinary inventory before releasing frames");
 return 0;
}
C
san=
case ${RS_DISCARD_UBSAN:-0} in
0);;
1) san='-fsanitize=undefined -fno-sanitize-recover=all';;
*) exit 2;;
esac
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror $san "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
