#!/bin/sh
# Extract the production helper and the exact force-write/ioctl dispatch.
# There is no live block device in this test.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT HUP INT TERM
src=minix/drivers/storage/vnd/vnd.c
cat >"$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#define OK 0
#define BDEV_FORCEWRITE 1
#define DIOCFLUSH 7
/* MINIX driver returns negative errno; libc errno is positive. */
#undef ENXIO
#define ENXIO (-6)
static struct { int fd; } state;
static int calls, outcome;
static int fsync(int fd) {
    assert(fd==3); calls++;
    if (outcome) { errno=outcome; return -1; }
    return 0;
}
C
# The return type is on a separate line in the production source.
printf 'static int\n' >>"$work/test.c"
sed -n '/^vnd_flush(void)/,/^}/p' "$src" >>"$work/test.c"
cat >>"$work/test.c" <<'C'
static int finish(int do_write, int flags) {
C
sed -n '/^[[:space:]]*if (do_write && (flags & BDEV_FORCEWRITE))/,/^[[:space:]]*}/p' "$src" >>"$work/test.c"
cat >>"$work/test.c" <<'C'
    return 512;
}
static int ioctl_case(unsigned req) {
    switch(req) {
C
sed -n '/^[[:space:]]*case DIOCFLUSH:/,+1p' "$src" >>"$work/test.c"
cat >>"$work/test.c" <<'C'
    default: return -1;
    }
}
int main(void) {
    state.fd=-1; assert(ioctl_case(DIOCFLUSH)==ENXIO && calls==0);
    state.fd=3; outcome=EIO;
    assert(ioctl_case(DIOCFLUSH)==-EIO && calls==1);
    assert(finish(1,BDEV_FORCEWRITE)==-EIO && calls==2);
    assert(finish(0,BDEV_FORCEWRITE)==512 && calls==2);
    assert(finish(1,0)==512 && calls==2);
    outcome=0;
    assert(ioctl_case(DIOCFLUSH)==OK && calls==3);
    assert(finish(1,BDEV_FORCEWRITE)==512 && calls==4);
    puts("PASS: VND actual flush and force-write propagate backing fsync errors");
}
C
${CC:-cc} -std=c99 -Wall -Wextra -Werror "$work/test.c" -o "$work/test"
"$work/test"

# Use the actual transfer routine, not just its return statement. A high
# SELF address must remain a full native pointer, while out-of-range remote
# grant IDs must be rejected before backing I/O or copy.
cat >"$work/transfer.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/types.h>
#define OK 0
#define SELF (-1)
#define VND_BUF_SIZE 65536
#define BDEV_FORCEWRITE 1
#define SCPVEC_NR 64
#define MIN(a,b) ((a)<(b)?(a):(b))
#undef EINVAL
#define EINVAL (-22)
#undef ENXIO
#define ENXIO (-6)
#undef EACCES
#define EACCES (-13)
typedef uintptr_t vir_bytes;
typedef int32_t cp_grant_id_t;
typedef int endpoint_t, devminor_t;
typedef uint64_t u64_t;
typedef struct { vir_bytes iov_addr, iov_size; } iovec_t;
struct vscp_vec {
    endpoint_t v_from,v_to; size_t v_bytes; cp_grant_id_t v_gid;
    size_t v_offset; vir_bytes v_addr;
};
struct device { u64_t dv_size,dv_base; };
static struct device disk={512,0};
static unsigned instance;
static char storage[512], stage[VND_BUF_SIZE];
static struct { int fd,rdonly; char *buf; } state={3,0,stage};
static int reads,writes,flushes,copies,flush_error;
static struct device *vnd_part(devminor_t m) { return m==0 ? &disk : NULL; }
static int fsync(int fd) {
    assert(fd==3); flushes++;
    if (flush_error) { errno=EIO; return -1; }
    return 0;
}
static ssize_t pread(int fd, void *b, size_t n, u64_t off) {
    assert(fd==3 && off+n<=sizeof(storage)); reads++;
    memcpy(b,storage+off,n); return (ssize_t)n;
}
static ssize_t pwrite(int fd, const void *b, size_t n, u64_t off) {
    assert(fd==3 && off+n<=sizeof(storage)); writes++;
    memcpy(storage+off,b,n); return (ssize_t)n;
}
static int sys_vsafecopy(struct vscp_vec *v, int n) {
    assert(n>0 && v[0].v_gid==7); copies++; return OK;
}
C
for fn in vnd_flush vnd_copy vnd_advance vnd_transfer; do
    case "$fn" in vnd_advance) printf 'static iovec_t *\n';; vnd_transfer) printf 'static ssize_t\n';; *) printf 'static int\n';; esac
    sed -n "/^${fn}(/,/^}/p" "$src"
done >>"$work/transfer.c"
cat >>"$work/transfer.c" <<'C'
int main(void) {
    unsigned char a[256],b[256];
    iovec_t v[2]={{(vir_bytes)a,sizeof(a)},{(vir_bytes)b,sizeof(b)}};
    memset(a,0x33,sizeof(a)); memset(b,0x77,sizeof(b));
    assert(vnd_transfer(0,1,0,SELF,v,2,BDEV_FORCEWRITE)==512);
    assert(writes==1 && flushes==1 && copies==0);
    assert(!memcmp(storage,a,256) && !memcmp(storage+256,b,256));
    memset(a,0,sizeof(a)); memset(b,0,sizeof(b));
    assert(vnd_transfer(0,0,0,SELF,v,2,0)==512 && reads==1 && !copies);
    for (unsigned i=0;i<256;i++) assert(a[i]==0x33 && b[i]==0x77);
    flush_error=1;
    assert(vnd_transfer(0,1,0,SELF,v,2,BDEV_FORCEWRITE)==-EIO);
    assert(writes==2 && flushes==2);
    v[0].iov_addr=(vir_bytes)INT32_MAX+1;
    assert(vnd_transfer(0,1,0,42,v,1,0)==EINVAL && writes==2 && copies==0);
    v[0].iov_addr=7; v[0].iov_size=(vir_bytes)INT_MAX+1;
    assert(vnd_transfer(0,1,0,42,v,1,0)==EINVAL && writes==2 && copies==0);
    v[0].iov_size=256;
    assert(vnd_transfer(0,1,0,42,v,1,0)==256 && writes==3 && copies==1);
    puts("PASS: actual VND native-width SELF data transfer and exact remote grant admission");
}
C
${CC:-cc} -std=c99 -Wall -Wextra -Werror "$work/transfer.c" -o "$work/transfer"
"$work/transfer"
