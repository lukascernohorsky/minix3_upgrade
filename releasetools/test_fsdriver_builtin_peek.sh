#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/types.h>
/* MINIX service-side errors are negative, unlike host libc errno. */
#undef EIO
#undef ENOMEM
#undef EINVAL
#undef ENOSYS
#define EIO (-5)
#define ENOMEM (-12)
#define EINVAL (-22)
#define ENOSYS (-78)
#define OK 0
#define SELF 1
#define FSC_READ 1
#define PROT_READ 1
#define PROT_WRITE 2
#define MAP_ANON 4
#define MAP_PRIVATE 8
#define MAP_FAILED ((void *)-1)
#define VMSF_ONCE 1
#define TRUE 1
typedef uint32_t u32_t;
struct fsdriver_data {int endpt; char *ptr; size_t size;};
struct fsdriver {ssize_t (*fdr_read)(ino_t,struct fsdriver_data *,size_t,off_t,int);};
static unsigned char data[4096];
static int allocs,releases,publishes,fsdriver_vmcache,fsdriver_device=1,fail_alloc,fail_publish;
static ssize_t result;
static off_t lastoffset=-4096;
static void *fake_mmap(void *p,size_t n,int prot,int flags,int fd,off_t off) {
    assert(!p && n==sizeof(data) && prot==(PROT_READ|PROT_WRITE) &&
        flags==(MAP_ANON|MAP_PRIVATE) && fd==-1 && !off);
    allocs++;if(fail_alloc)return MAP_FAILED;memset(data,0xff,n);return data;
}
static int fake_munmap(void *p,size_t n){assert(p==data && n==sizeof(data));releases++;return 0;}
#define mmap fake_mmap
#define munmap fake_munmap
static ssize_t source(ino_t ino,struct fsdriver_data *p,size_t n,off_t pos,int call) {
    assert(ino==7 && p->endpt==SELF && p->ptr==(char *)data && n==sizeof(data) &&
        p->size==n && pos==0 && call==FSC_READ);
    if(result>0 && (size_t)result<=n)memset(data,0xaa,result);
    return result;
}
static int vm_set_cacheblock(void *p,int dev,off_t off,ino_t ino,off_t pos,u32_t *flags,int n,int opts) {
    assert(p==data && dev==1 && off==lastoffset+4096 && ino==7 && !pos && flags &&
        n==sizeof(data) && opts==VMSF_ONCE && result>0 && result<=n);
    for(int i=0;i<n;i++) assert(data[i]==(i<result?0xaa:0));
    publishes++;
    if(fail_publish)return EIO;
    lastoffset=off;return OK;
}
C
awk 'last=="static ssize_t"&&/^builtin_peek\(/{print last;p=1}p{print}p&&/^}/{p=0;n++}{last=$0}END{if(n!=1)exit 1}' minix/lib/libfsdriver/call.c >> "$work/test.c"
cat >> "$work/test.c" <<'C'
int main(void) {
    struct fsdriver f={source};
    for(int i=0;i<32;i++) {
        allocs=releases=publishes=0;fail_alloc=fail_publish=0;
        result=0;assert(builtin_peek(&f,7,4096,0)==0 && !publishes);
        result=4097;assert(builtin_peek(&f,7,4096,0)==EIO && !publishes);
        result=-1;assert(builtin_peek(&f,7,4096,0)==-1 && !publishes);
        result=17;fail_publish=1;
        assert(builtin_peek(&f,7,4096,0)==EIO && publishes==1);
        fail_publish=0;assert(builtin_peek(&f,7,4096,0)==17 && publishes==2);
        result=4096;assert(builtin_peek(&f,7,4096,0)==4096 && publishes==3);
        assert(allocs==6 && releases==6);
        fail_alloc=1;assert(builtin_peek(&f,7,4096,0)==ENOMEM && releases==6);
        assert(builtin_peek(&f,7,0,0)==EINVAL && allocs==7);
    }
    puts("PASS: actual FS driver one-use peek EOF, short tail, invalid count and failure cleanup (32 lifecycles)");
}
C
for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
    ${CC:-cc} -std=gnu99 -Wall -Wextra -Werror $flags "$work/test.c" -o "$work/test"
    "$work/test"
done
