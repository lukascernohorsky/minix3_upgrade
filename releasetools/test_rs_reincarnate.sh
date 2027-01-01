#!/bin/sh
# Actual clone/reincarnation logic with inert registry and process boundaries.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stddef.h>
#include <stdio.h>
#define OK 0
#define FALSE 0
#define NONE 32760
#define RS_IN_USE 1
#define RS_ACTIVE 2
#define RS_LATEREPLY 4
#define RS_DEAD 8
#define DYN_PRIV_ID 1
#define LU_SYS_PROC 2
#define RST_SYS_PROC 4
#define SF_USE_COPY 1
#undef ERESTART
#define ERESTART 200
#define SEF_INIT_FRESH 1
#define _ENDPOINT_P(e) (e)
struct priv { int s_flags, s_init_flags, extra; };
struct rprocpub { int endpoint, in_use, sys_flags; };
struct rproc {
    struct rprocpub *r_pub;
    struct rproc *r_old_rp,*r_new_rp,*r_prev_rp,*r_next_rp;
    int r_flags,r_caller,r_caller_request,r_pid,r_restarts,r_init_err;
    char *r_exec; size_t r_exec_len;
    struct priv r_priv;
};
static struct rprocpub public[2];
static struct rproc slots[2], *registry[16];
/* Access would be out of bounds before a real endpoint exists. */
#define rproc_ptr registry
static int alloc_error, priv_error, start_error, starts, shares;
static int alloc_slot(struct rproc **rp) {
    assert(!(slots[1].r_flags&RS_IN_USE));
    if(alloc_error)return alloc_error;
    *rp=&slots[1];(*rp)->r_pid=-1; public[1].endpoint=NONE;public[1].in_use=0;
    return OK;
}
static int sys_getpriv(struct priv *p,int endpoint) {
    assert(endpoint==3);
    *p=(struct priv){LU_SYS_PROC|RST_SYS_PROC,7,9};
    return priv_error;
}
static void build_cmd_dep(struct rproc *rp) {assert(rp==&slots[1] && rp->r_pub==&public[1]);}
static void share_exec(struct rproc *dest,struct rproc *src) {
    assert(dest==&slots[1] && src==&slots[0]);++shares;
    dest->r_exec=src->r_exec;dest->r_exec_len=src->r_exec_len;
}
static int start_service(struct rproc *rp,int flags) {
    assert(rp==&slots[1] && flags==SEF_INIT_FRESH);
    assert(rp->r_flags==RS_IN_USE && rp->r_pub->endpoint==NONE && !rp->r_pub->in_use);
    assert(registry[3]==&slots[0]); ++starts;
    if(start_error) { rp->r_flags=0; rp->r_restarts=77; return start_error; }
    rp->r_pub->endpoint=4;rp->r_pub->in_use=1; registry[4]=rp;
    return OK;
}
C
awk '/^int clone_slot\(/ {p=1;n++} p{print} p&&/^}/{p=0;exit} END{if(n!=1)exit 1}' "$root/minix/servers/rs/manager.c" >> "$work/test.c"
awk '/^void reincarnate_service\(/ {p=1;n++} p{print} p&&/^}/{p=0;exit} END{if(n!=1)exit 1}' "$root/minix/servers/rs/manager.c" >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static char image[32];
static void reset(void) {
    public[0]=(struct rprocpub){3,1,0};public[1]=(struct rprocpub){NONE,0,0};
    slots[0]=(struct rproc){.r_pub=&public[0],.r_flags=RS_IN_USE|RS_ACTIVE|RS_LATEREPLY|RS_DEAD,
        .r_caller=6,.r_caller_request=99,.r_pid=8,.r_restarts=4,.r_priv={0,0,1},.r_exec=image,.r_exec_len=sizeof image};
    slots[1]=(struct rproc){.r_pub=&public[1]};
    registry[3]=&slots[0];registry[4]=NULL;
}
int main(void) {
    struct rproc *clone=NULL;
    reset(); alloc_error=ENOMEM; assert(clone_slot(&slots[0],&clone)==ENOMEM && !clone);
    alloc_error=0;priv_error=EIO;
    assert(clone_slot(&slots[0],&clone)==EIO && !clone && !slots[1].r_flags && slots[0].r_priv.extra==1);
    assert(registry[3]==&slots[0]);priv_error=0;
    assert(clone_slot(&slots[0],&clone)==OK && clone==&slots[1]);
    assert(clone->r_flags==RS_IN_USE && clone->r_pid==-1 && clone->r_caller==NONE && !clone->r_caller_request);
    assert(clone->r_pub->endpoint==NONE && !clone->r_pub->in_use && !clone->r_exec && !clone->r_exec_len);
    assert(slots[0].r_flags&RS_LATEREPLY); assert(clone->r_priv.s_flags==DYN_PRIV_ID && !clone->r_priv.s_init_flags);
    reset();public[0].sys_flags=SF_USE_COPY;assert(clone_slot(&slots[0],&clone)==OK);
    assert(shares==1 && clone->r_exec==image && clone->r_exec_len==sizeof image);
    reset();start_error=EIO;reincarnate_service(&slots[0]);
    assert(starts==1 && !slots[1].r_flags && slots[1].r_restarts==77 && registry[3]==&slots[0] && !registry[4]);
    reset();start_error=0;reincarnate_service(&slots[0]);
    assert(starts==2 && slots[1].r_restarts==5 && registry[3]==&slots[0] && registry[4]==&slots[1]);
    puts("PASS: actual RS clone and reincarnation preserve registry ownership and failed startup state; no copied pending reply");
    return 0;
}
C
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror -fsanitize=undefined -fno-sanitize-recover=all "$work/test.c" -o "$work/test"
"$work/test"
