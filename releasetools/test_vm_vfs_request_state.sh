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
static struct vmproc vmproc[2]={{0,0},{9,0}};
typedef void (*vfs_callback_t)(struct vmproc *,message *,void *,void *);
enum { OK=0, SUSPEND=-1, VFS_VMCALL=1, VFS_PROC_NR=2, AMF_NOREPLY=4,
    VMF_EXITING=2, VMVFSREQ_FDLOOKUP=11, VMVFSREQ_FDCLOSE=12 };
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
cat > "$work/test.c" <<'C'
#include "model.h"
#include "queue.inc"
static unsigned called;
static message want;
static void ready(struct vmproc *p,message *reply,void *arg,void *state)
{
    (void)reply;
    assert(p==&vmproc[1] && arg==&want && state);
    assert(!memcmp(state,&want,sizeof(want)));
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
    m.VMV_ENDPOINT=9;
    m.VMV_RESULT=result;
    m.VMV_FD=fd;
    assert(do_vfs_reply(&m)==SUSPEND);
}
static void reply(void) { reply_with(OK,0); }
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
    puts("PASS: real VM VFS queue body, copied IPC state, allocation rollback and rejected lookup descriptor close");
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
