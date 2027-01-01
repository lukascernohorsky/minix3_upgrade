#!/bin/sh
# Actual RS source bookkeeping, no live process or privileged action.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <stddef.h>
#define OK 0
#define NONE (-1)
#define NR_SYS_PROCS 3
#define NR_PROCS 4
#define RS_IN_USE 1
#define SF_USE_COPY 2
#define FALSE 0
struct rprocpub { int endpoint, in_use, sys_flags; };
struct rproc { struct rprocpub *r_pub; int r_flags, r_pid;
 struct rproc *r_prev_rp, *r_next_rp, *r_old_rp, *r_new_rp; };
static struct rproc rproc[NR_SYS_PROCS], *rproc_ptr[NR_PROCS];
static struct rprocpub pub[NR_SYS_PROCS];
static unsigned replies, frees;
static void late_reply(struct rproc *rp, int result) { assert(rp && result == OK); ++replies; }
static void free_exec(struct rproc *rp) { assert(rp && (rp->r_pub->sys_flags & SF_USE_COPY)); ++frees; }
static int rs_isokendpt(int endpoint, int *slot) { *slot=endpoint; return endpoint>=0 && endpoint<NR_PROCS ? OK : EINVAL; }
C
awk '/^int alloc_slot\(rpp\)/ {p=1} /^void free_slot\(rp\)/ {p=1} p {print} p && /^}/ {p=0; found++} END {if(found!=2)exit 1}' "$root/minix/servers/rs/manager.c" >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
int main(void) {
 struct rproc *p;
 for (unsigned i=0;i<NR_SYS_PROCS;++i) rproc[i].r_pub=&pub[i];
 /* One ordinary published service stays installed. */
 rproc[0].r_flags=RS_IN_USE; rproc[0].r_pid=8;
 pub[0].endpoint=1; pub[0].in_use=1; rproc_ptr[1]=&rproc[0];
 assert(alloc_slot(&p)==OK && p==&rproc[1]);
 assert(p->r_pid==-1 && p->r_pub->endpoint==NONE && !p->r_pub->in_use);
 free_slot(p);
 assert(replies==1 && frees==0 && rproc_ptr[1]==&rproc[0]);
 /* Ordinary reused slot acquires and then releases its own mapping. */
 assert(alloc_slot(&p)==OK && p==&rproc[1]);
 p->r_flags=RS_IN_USE; p->r_pid=9; p->r_pub->endpoint=2; p->r_pub->in_use=1; p->r_pub->sys_flags=SF_USE_COPY; rproc_ptr[2]=p;
 free_slot(p);
 assert(replies==2 && frees==1 && !rproc_ptr[2] && rproc_ptr[1]==&rproc[0]);
 assert(!p->r_flags && p->r_pid==-1 && !p->r_pub->in_use && p->r_pub->endpoint==NONE);
 assert(alloc_slot(&p)==OK && p==&rproc[1] && p->r_pub->endpoint==NONE);
 /* A detached former record can retain an endpoint after ordinary
  * ownership transfer. Cleanup must leave the current owner intact. */
 p->r_pub->endpoint=1;
 p->r_pub->sys_flags=0;
 free_slot(p);
 assert(replies==3 && frees==1 && rproc_ptr[1]==&rproc[0]);
 assert(p->r_pub->endpoint==NONE);
 /* Ordinary failed preparation of a replacement: the released record
  * must not remain in the active service's instance list. */
 assert(alloc_slot(&p)==OK && p==&rproc[1]);
 p->r_flags=RS_IN_USE;
 rproc[0].r_new_rp=p; p->r_old_rp=&rproc[0];
 free_slot(p);
 assert(!rproc[0].r_new_rp && !p->r_old_rp);
 assert(rproc[0].r_flags==RS_IN_USE && rproc_ptr[1]==&rproc[0]);
 assert(alloc_slot(&p)==OK && p==&rproc[1]);
 /* Both replica directions and the other version direction. */
 p->r_flags=RS_IN_USE;
 p->r_next_rp=&rproc[0]; rproc[0].r_prev_rp=p;
 p->r_prev_rp=&rproc[2]; rproc[2].r_next_rp=p;
 p->r_new_rp=&rproc[2]; rproc[2].r_old_rp=p;
 free_slot(p);
 assert(!rproc[0].r_prev_rp && !rproc[2].r_next_rp && !rproc[2].r_old_rp);
 assert(!p->r_prev_rp && !p->r_next_rp && !p->r_old_rp && !p->r_new_rp);
 /* A former association cannot discard a peer's different owner. */
 assert(alloc_slot(&p)==OK && p==&rproc[1]);
 p->r_flags=RS_IN_USE;
 p->r_old_rp=&rproc[0]; rproc[0].r_new_rp=&rproc[2];
 p->r_next_rp=&rproc[2]; rproc[2].r_prev_rp=&rproc[0];
 free_slot(p);
 assert(rproc[0].r_new_rp==&rproc[2] && rproc[2].r_prev_rp==&rproc[0]);
 assert(!p->r_old_rp && !p->r_next_rp && rproc_ptr[1]==&rproc[0]);
 assert(replies==6 && frees==1);
 puts("PASS: actual RS slot acquisition and release preserve registry and instance ownership");
 return 0;
}
C
san=
case ${RS_SLOT_UBSAN:-0} in
0);;
1) san='-fsanitize=undefined -fno-sanitize-recover=all';;
*) exit 2;;
esac
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror $san "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
