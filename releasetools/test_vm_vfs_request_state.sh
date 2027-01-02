#!/bin/sh
# Host-only isolated execution of the actual VM request queue body.
# Stub allocation and IPC only; native compilation checks real ABI types.
set -eu
cd "$(dirname "$0")/.."
root=$PWD
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$work/model.h" <<'C'
#include <assert.h>
#include <errno.h>
#include <limits.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef int endpoint_t;
typedef uint64_t u64_t;
typedef uint32_t u32_t;
typedef union {
    struct {
        int m_type, VFS_VMCALL_REQ, VFS_VMCALL_FD, VFS_VMCALL_REQID;
        endpoint_t VFS_VMCALL_ENDPOINT;
        u64_t VFS_VMCALL_OFFSET;
        u32_t VFS_VMCALL_LENGTH;
        int VMV_REQID;
        endpoint_t VMV_ENDPOINT;
        int VMV_RESULT, VMV_FD;
    };
    unsigned char raw[IPC_BYTES];
} message __attribute__((aligned(16)));
_Static_assert(sizeof(message)==IPC_BYTES, "fixture IPC envelope");
struct vmproc { endpoint_t vm_endpoint; int vm_flags; };
static struct vmproc vmproc[2]={{10,0},{9,0}};
typedef void (*vfs_callback_t)(struct vmproc *,message *,void *,void *);
enum { OK=0, SUSPEND=-1, NONE=-1, VFS_VMCALL=1, VFS_PROC_NR=2, AMF_NOREPLY=4,
    VMF_EXITING=2, VMVFSREQ_FDLOOKUP=11, VMVFSREQ_FDCLOSE=12, VMVFSREQ_FDIO=13 };
static int allocs, fail_after=-1, sends, endpoint_live=1;
static message sent;
static void *slaballoc(size_t n)
{
    assert(n<=200);
    if(fail_after==0) return NULL;
    if(fail_after>0) --fail_after;
    void *p=malloc(n);
    if(p) ++allocs;
    return p;
}
static void slabfree(void *p,size_t n)
{
    assert(p && n<=200 && allocs>0);
    --allocs;
    free(p);
}
#define SLABALLOC(var) (var=slaballoc(sizeof(*var)))
#define SLABFREE(ptr) do {slabfree(ptr,sizeof(*(ptr)));(ptr)=NULL;} while(0)
static int asynsend3(endpoint_t ep, message *m, int flags)
{
    assert(ep==VFS_PROC_NR && flags==AMF_NOREPLY);
    sent=*m;
    ++sends;
    return OK;
}
static int vm_isokendpt(endpoint_t ep,int *p)
{
    if(ep==10) { *p=0; return OK; }
    if(ep!=9 || !endpoint_live) return EINVAL;
    *p=1;
    return OK;
}
#define panic(...) abort()
C
# The queue types and functions are taken from the production source;
# omit only real MINIX includes for this explicitly isolated host model.
awk '/^#define STATELEN / {p=1;n++} p {print} END {if(n!=1)exit 1}' \
    "$root/minix/servers/vm/vfs.c" > "$work/queue.inc"
# Test real fdref acquisition/dedup/teardown using the same queue.
awk '/^struct fdref \{/ {p=1;n++} p {print} p&&/^};/ {p=0} END {if(n!=1)exit 1}' \
    "$root/minix/servers/vm/fdref.h" > "$work/fdref.inc"
printf '%s\n' 'static struct fdref *fdrefs;' >> "$work/fdref.inc"
awk '/^static struct fdref \*fdref_new\(/ {p=1;n++} p {print} END {if(n!=1)exit 1}' \
    "$root/minix/servers/vm/fdref.c" >> "$work/fdref.inc"
cat > "$work/test.c" <<'C'
#include <sys/types.h>
#include "model.h"
#include "queue.inc"
struct fdref;
struct vir_region {
    struct vmproc *parent;
    struct { struct { struct fdref *fdref; } file; } param;
};
#include "fdref.inc"
static unsigned called;
static int check_quiescence_callback;
static message want;
static void ready(struct vmproc *p,message *reply,void *arg,void *state)
{
    (void)reply;
    assert(p==&vmproc[1] && arg==&want && state);
    assert(!memcmp(state,&want,sizeof(want)));
    if(check_quiescence_callback) {
        assert(vfs_image_busy(p->vm_endpoint));
        assert(vfs_image_transition_begin(p->vm_endpoint)==EBUSY);
    }
    ++called;
}
static unsigned lookup_called;
static int take_lookup;
static void lookup_done(struct vmproc *p,message *reply,void *arg,void *state)
{
    assert(p==&vmproc[1] && arg && state);
    assert(!memcmp(state,&want,sizeof(want)));
    if(reply->VMV_RESULT==OK && take_lookup) *(int *)arg=1;
    ++lookup_called;
}
static void reply_with(int result,int fd)
{
    message m={0};
    m.VMV_REQID=sent.VFS_VMCALL_REQID;
    m.VMV_ENDPOINT=sent.VFS_VMCALL_ENDPOINT;
    m.VMV_RESULT=result;
    m.VMV_FD=fd;
    assert(do_vfs_reply(&m)==SUSPEND);
}
static void reply(void) { reply_with(OK,0); }
static unsigned cancelled;
static int retired;
static void cancelled_read(struct vmproc *p,message *reply,void *arg,void *state)
{
    assert(p==(retired?NULL:&vmproc[1]));
    assert(reply->VMV_RESULT==EFAULT && reply->VMV_ENDPOINT==9);
    assert(arg==&want && state && !memcmp(state,&want,sizeof(want)));
    ++cancelled;
    /* A callback may enqueue ordinary work for another live process. */
    assert(vfs_request(VMVFSREQ_FDIO,50,&vmproc[0],0,1,
        NULL,NULL,NULL,0)==OK);
}
int main(void)
{
    message source={0};
    for(size_t i=0;i<sizeof(source.raw);++i) source.raw[i]=(unsigned char)(i*3u);
    want=source;
    assert(vfs_request(1,3,&vmproc[1],0,0,ready,&want,&source,sizeof(source))==OK);
    assert(allocs==2 && sends==1);
    memset(&source,0,sizeof(source));
    assert(vfs_request(2,4,&vmproc[1],0,0,NULL,NULL,NULL,0)==OK);
    assert(allocs==3 && sends==1);
    reply();
    assert(called==1 && allocs==1 && sends==2 && sent.VFS_VMCALL_FD==4);
    reply();
    assert(allocs==0 && !active && !first_queued);
    fail_after=1; /* request allocation succeeds; separate state does not */
    assert(vfs_request(1,3,&vmproc[1],0,0,ready,&want,&want,sizeof(want))==ENOMEM);
    assert(allocs==0 && sends==2 && !active && !first_queued);
    fail_after=0;
    assert(vfs_request(1,3,&vmproc[1],0,0,ready,&want,&want,sizeof(want))==ENOMEM);
    assert(allocs==0 && sends==2);
    fail_after=-1;
    assert(vfs_request(1,3,&vmproc[1],0,0,ready,&want,NULL,1)==EINVAL);
    assert(vfs_request(1,3,&vmproc[1],0,0,ready,&want,&want,-1)==EINVAL);
    assert(vfs_request(1,3,&vmproc[1],0,0,ready,&want,&want,(int)STATELEN+1)==EINVAL);
    assert(!allocs && sends==2 && called==1);
    /* A rejected successful lookup returns the VFS-owned duplicate
     * via the request node itself, even when new allocations fail. */
    assert(vfs_request(VMVFSREQ_FDLOOKUP,3,&vmproc[1],0,0,
        lookup_done,NULL,&want,sizeof(want))==OK);
    int prior=sent.VFS_VMCALL_REQID;
    fail_after=0;
    reply_with(OK,21);
    assert(lookup_called==1 && allocs==1 && sent.VFS_VMCALL_REQ==VMVFSREQ_FDCLOSE);
    assert(sent.VFS_VMCALL_FD==21 && sent.VFS_VMCALL_REQID!=prior);
    reply();
    assert(!allocs && !active && !first_queued);
    fail_after=-1;
    assert(vfs_request(VMVFSREQ_FDLOOKUP,3,&vmproc[1],0,0,
        lookup_done,NULL,&want,sizeof(want))==OK);
    vmproc[1].vm_flags=VMF_EXITING;
    fail_after=0;
    reply_with(OK,22);
    assert(lookup_called==1 && allocs==1 && sent.VFS_VMCALL_FD==22);
    reply();
    assert(!allocs && !active && !first_queued);
    vmproc[1].vm_flags=0;
    fail_after=-1;
    assert(vfs_request(VMVFSREQ_FDLOOKUP,3,&vmproc[1],0,0,
        lookup_done,NULL,&want,sizeof(want))==OK);
    endpoint_live=0; fail_after=0;
    reply_with(OK,24);
    assert(lookup_called==1 && allocs==1 && sent.VFS_VMCALL_FD==24);
    reply();
    assert(!allocs && !active && !first_queued);
    endpoint_live=1; fail_after=-1; take_lookup=1;
    assert(vfs_request(VMVFSREQ_FDLOOKUP,3,&vmproc[1],0,0,
        lookup_done,NULL,&want,sizeof(want))==OK);
    reply_with(OK,23);
    assert(lookup_called==2 && !allocs && !active && !first_queued);
    assert(vfs_request(VMVFSREQ_FDLOOKUP,3,&vmproc[1],0,0,
        lookup_done,NULL,&want,sizeof(want))==OK);
    reply_with(EINVAL,0);
    assert(lookup_called==3 && !allocs && !active && !first_queued);
    /* Reserving the descriptor's final close is itself fallible, and
     * the FDLOOKUP owner remains responsible if either object fails. */
    int adopted=9;
    fail_after=0;
    assert(!fdref_dedup_or_new(123,456,30,1,&adopted) && !adopted && !allocs);
    fail_after=1;
    assert(!fdref_dedup_or_new(123,456,30,1,&adopted) && !adopted && !allocs);
    fail_after=-1;
    struct fdref *fr=fdref_dedup_or_new(123,456,30,1,&adopted);
    assert(fr && adopted && allocs==2 && !fr->refcount);
    struct vir_region a={.parent=&vmproc[1]}, b={.parent=&vmproc[1]};
    fdref_ref(fr,&a);
    fail_after=0;
    assert(fdref_dedup_or_new(123,456,31,1,&adopted)==fr && !adopted);
    fdref_ref(fr,&b);
    fdref_deref(&a);
    assert(fr->refcount==1 && allocs==2 && !a.param.file.fdref);
    fail_after=-1;
    /* Queued I/O must not be overtaken by a reserved final close. */
    assert(vfs_request(1,8,&vmproc[1],0,0,NULL,NULL,NULL,0)==OK);
    assert(vfs_request(2,30,&vmproc[1],0,1,NULL,NULL,NULL,0)==OK);
    fail_after=0;
    fdref_deref(&b);
    assert(!fdrefs && !b.param.file.fdref && allocs==3);
    reply();
    assert(sent.VFS_VMCALL_REQ==2 && sent.VFS_VMCALL_FD==30);
    reply();
    assert(sent.VFS_VMCALL_REQ==VMVFSREQ_FDCLOSE && sent.VFS_VMCALL_FD==30);
    reply();
    assert(!allocs && !active && !first_queued && !last_queued);
    /* Two ordinary exec mappings may retain distinct VM descriptors
     * for the same inode. An exact owned descriptor must be selected
     * before the inode-dedup fallback, independent of list order. */
    for (unsigned round=0; round<32; ++round) {
        fail_after=-1;
        struct vir_region left={.parent=&vmproc[1]},right={.parent=&vmproc[1]},
            same={.parent=&vmproc[1]};
        struct fdref *first=fdref_dedup_or_new(123,456,30,0,NULL);
        assert(first);fdref_ref(first,&left);
        struct fdref *second=fdref_dedup_or_new(123,456,31,0,NULL);
        assert(second && second!=first);fdref_ref(second,&right);
        assert(fdrefs==second && second->next==first && allocs==4);
        assert(fdref_dedup_or_new(123,456,30,1,&adopted)==first && adopted);
        fdref_ref(first,&same);
        assert(fdref_dedup_or_new(123,456,31,1,&adopted)==second && adopted);
        assert(fdref_dedup_or_new(123,456,32,1,&adopted)==second && !adopted);
        fdref_deref(&left);
        assert(first->refcount==1 && allocs==4);
        fdref_deref(&right);
        assert(sent.VFS_VMCALL_REQ==VMVFSREQ_FDCLOSE && sent.VFS_VMCALL_FD==31);
        reply();
        assert(first->refcount==1 && allocs==2 && fdrefs==first);
        fdref_deref(&same);
        assert(sent.VFS_VMCALL_REQ==VMVFSREQ_FDCLOSE && sent.VFS_VMCALL_FD==30);
        reply();
        assert(!fdrefs && !allocs && !active && !first_queued && !last_queued);
    }
    puts("PASS: exact ordinary file descriptor reuse precedes inode deduplication (32 lifecycles)");
    /* Do not dispatch queued reads/lookups for a process that has exited.
     * Preserve an unrelated live request and the descriptor close, and
     * place any callback-enqueued work after existing queued requests. */
    for (retired=0; retired<=1; ++retired) {
        fail_after=-1;
        int before=sends;
        unsigned prior_lookup=lookup_called, prior_cancelled=cancelled;
        assert(vfs_request(VMVFSREQ_FDIO,40,&vmproc[0],0,1,NULL,NULL,NULL,0)==OK);
        assert(vfs_request(VMVFSREQ_FDLOOKUP,3,&vmproc[1],0,0,
            lookup_done,NULL,&want,sizeof(want))==OK);
        assert(vfs_request(VMVFSREQ_FDIO,41,&vmproc[1],0,1,
            cancelled_read,&want,&want,sizeof(want))==OK);
        struct vfs_request_node *close=vfs_close_reserve();
        assert(close);
        vfs_close_reserved(close,41,9);
        assert(vfs_request(VMVFSREQ_FDIO,42,&vmproc[0],0,1,NULL,NULL,NULL,0)==OK);
        if (retired) endpoint_live=0;
        else vmproc[1].vm_flags=VMF_EXITING;
        assert(sends==before+1 && sent.VFS_VMCALL_FD==40);
        reply();
        assert(lookup_called==prior_lookup && cancelled==prior_cancelled+1);
        assert(sends==before+2 && sent.VFS_VMCALL_REQ==VMVFSREQ_FDCLOSE && sent.VFS_VMCALL_FD==41);
        reply();
        assert(sends==before+3 && sent.VFS_VMCALL_FD==42 && sent.VFS_VMCALL_ENDPOINT==10);
        reply();
        assert(sends==before+4 && sent.VFS_VMCALL_FD==50 && sent.VFS_VMCALL_ENDPOINT==10);
        reply();
        assert(!allocs && !active && !first_queued && !last_queued);
        endpoint_live=1; vmproc[1].vm_flags=0;
    }
    for (unsigned i=0;i<64;++i) {
        assert(!vfs_image_busy(9)&&!vfs_image_busy(10));
        assert(vfs_request(VMVFSREQ_FDIO,50,&vmproc[0],0,1,NULL,NULL,NULL,0)==OK);
        assert(vfs_request(VMVFSREQ_FDLOOKUP,3,&vmproc[1],0,0,
            lookup_done,NULL,&want,sizeof(want))==OK);
        assert(vfs_request(VMVFSREQ_FDIO,51,&vmproc[1],0,1,
            ready,&want,&want,sizeof(want))==OK);
        assert(vfs_image_busy(9)&&vfs_image_busy(10));
        assert(vfs_image_transition_begin(9)==EBUSY); /* queued */
        reply();
        assert(vfs_image_transition_begin(9)==EBUSY); /* active lookup */
        take_lookup=1;reply_with(OK,3);
        assert(vfs_image_transition_begin(9)==EBUSY); /* active read */
        check_quiescence_callback=1;reply();check_quiescence_callback=0;
        assert(vfs_image_transition_begin(9)==OK&&vfs_image_transition_held(9));
        /* Existing descriptor closes and unrelated live work may proceed
         * while the ordinary image transition excludes new target I/O. */
        struct vfs_request_node *close=vfs_close_reserve();assert(close);
        vfs_close_reserved(close,51,9);
        int before_allocs=allocs,before_sends=sends;
        assert(vfs_request(VMVFSREQ_FDLOOKUP,3,&vmproc[1],0,0,
            lookup_done,NULL,&want,sizeof(want))==EBUSY);
        assert(vfs_request(VMVFSREQ_FDIO,51,&vmproc[1],0,1,
            ready,&want,&want,sizeof(want))==EBUSY);
        assert(allocs==before_allocs&&sends==before_sends);
        assert(vfs_request(VMVFSREQ_FDIO,52,&vmproc[0],0,1,NULL,NULL,NULL,0)==OK);
        assert(vfs_image_transition_held(9));
        reply();reply();
        assert(vfs_image_transition_held(9)&&vfs_image_transition_end(9)==OK);
        assert(vfs_request(VMVFSREQ_FDIO,53,&vmproc[1],0,1,
            ready,&want,&want,sizeof(want))==OK);
        reply();
        assert(!allocs&&!active&&!first_queued&&!last_queued&&!vfs_image_busy(9));
    }
    puts("PASS: ordinary VFS image-transition quiescence, FIFO descriptor close and unrelated requests (64 lifecycles)");
    puts("PASS: real VM VFS FIFO, full callback state, descriptor adoption, reserved final close and cancellation of unsent I/O");
    return 0;
}
C
for bytes in 64 128; do
    for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
        "${CC:-cc}" -std=gnu99 -Wall -Wextra -Werror -O2 $flags \
            -DIPC_BYTES="$bytes" -I"$work" "$work/test.c" -o "$work/test"
        "$work/test"
    done
done

# Exercise the exact historical/native page-fault aliases in com.h and
# the real generic message record. Freestanding ELF32/ELF64 objects
# require neither a 32-bit glibc nor a runnable 32-bit host.
awk '/^typedef struct \{/ {p=1;buf=$0 "\n";next} p {buf=buf $0 "\n"} p&&/^} mess_1;/ {printf "%s",buf;n++;p=0} p&&/^} / {p=0} END {if(n!=1)exit 1}' \
    "$root/minix/include/minix/ipc.h" > "$work/mess1.inc"
cat > "$work/pf.c" <<'C'
typedef __UINT64_TYPE__ uint64_t;
typedef __UINT8_TYPE__ uint8_t;
#include "mess1.inc"
typedef struct { mess_1 m_m1; } message;
#define m1_ull1 m_m1.m1ull1
#define m1_i1 m_m1.m1i1
#define m1_i2 m_m1.m1i2
#include "minix/com.h"
#if defined(__x86_64__) && defined(__LP64__)
_Static_assert(sizeof(((message *)0)->VPF_ADDR)==8,"native CR2 width");
#else
_Static_assert(sizeof(((message *)0)->VPF_ADDR)==4,"legacy PF address unchanged");
#endif
_Static_assert(sizeof(((message *)0)->VPF_FLAGS)==4,"PF flags width");
int main(void)
{
    message m={0};
#if defined(__x86_64__) && defined(__LP64__)
    m.VPF_ADDR=0x100000abcULL;
    if (m.VPF_ADDR!=0x100000abcULL) return 1;
#else
    m.VPF_ADDR=0x10000abc;
    if (m.VPF_ADDR!=0x10000abc) return 1;
#endif
    m.VPF_FLAGS=7;
    return m.VPF_FLAGS!=7;
}
C
for bits in 32 64; do
    "${CC:-cc}" -m"$bits" -ffreestanding -std=gnu99 -Wall -Wextra -Werror \
        -I"$root/minix/include" -I"$work" -c "$work/pf.c" -o "$work/pf-$bits.o"
done
"${CC:-cc}" -m64 "$work/pf-64.o" -o "$work/pf"
"$work/pf"
echo 'PASS: actual page-fault message field retains i386 width and native 64-bit addresses'
