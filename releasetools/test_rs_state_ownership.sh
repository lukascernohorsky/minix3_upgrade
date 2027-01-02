#!/bin/sh
# Actual RS state-preparation ownership with inert local allocations/copies.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define OK 0
#define SELF 1
#define VM_PROC_NR 2
#define RS_PROC_NR 3
#define VM_RS_UPDATE 4
#define SEF_LU_STATE_EVAL 5
#define IPCF_MAX_ELEMENTS 4
#define IPCF_MATCH_M_TYPE 1
#define IPCF_MATCH_M_SOURCE 2
#define IPCF_EL_WHITELIST 4
#define ANY_USR 20
#define ANY_SYS 21
#define ANY_TSK 22
typedef int endpoint_t;
typedef uintptr_t vir_bytes;
typedef struct { int flags; endpoint_t m_source; int m_type; } ipc_filter_el_t;
struct rs_ipc_filter_el { int flags; char m_label[32]; int m_type; };
struct rs_state_data {
 size_t size;
 void *ipcf_els;
 size_t ipcf_els_size;
 int ipcf_els_gid;
 void *eval_addr;
 size_t eval_len;
 int eval_gid;
};
static unsigned alloc_calls, copies, outstanding, fail_alloc, fail_copy;
static void *tracked_malloc(size_t n) {
 void *p;
 if (++alloc_calls == fail_alloc) return NULL;
 p=malloc(n);
 assert(p); ++outstanding;
 return p;
}
static void tracked_free(void *p) {
 if (p) { assert(outstanding); --outstanding; free(p); }
}
static int sys_datacopy(endpoint_t src, vir_bytes from, endpoint_t dst,
 vir_bytes to, size_t n) {
 assert(src == 10 && dst == SELF);
 if (++copies == fail_copy) return EIO;
 memcpy((void *)to,(const void *)from,n);
 return OK;
}
static int ds_retrieve_label_endpt(const char *label, endpoint_t *ep) {
 (void)label; (void)ep; return ESRCH;
}
#define malloc tracked_malloc
#define free tracked_free
C
awk '/^int init_state_data\(/ {p=1} p {print} p && /^}/ {p=0; found++} END {if(found!=1)exit 1}' "$root/minix/servers/rs/manager.c" >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
static struct rs_ipc_filter_el fixture[2][IPCF_MAX_ELEMENTS];
static char expression[]="ordinary";
static struct rs_state_data src, dst;
static void reset(void) {
 assert(!outstanding);
 alloc_calls=copies=fail_alloc=fail_copy=0;
 memset(&src,0,sizeof(src)); memset(&dst,0,sizeof(dst));
 src.size=sizeof(src); src.eval_addr=expression;
 src.eval_len=strlen(expression); src.ipcf_els=fixture;
 src.ipcf_els_size=sizeof(fixture);
 dst.eval_gid=-1; dst.ipcf_els_gid=-1;
}
static void empty(void) {
 assert(!outstanding);
 assert(!dst.size && !dst.eval_addr && !dst.eval_len);
 assert(!dst.ipcf_els && !dst.ipcf_els_size);
 assert(dst.eval_gid==-1 && dst.ipcf_els_gid==-1);
}
static void release(void) {
 assert(dst.eval_gid==-1 && dst.ipcf_els_gid==-1);
 free(dst.eval_addr); free(dst.ipcf_els);
 assert(!outstanding);
}
int main(void) {
 reset(); fail_alloc=1;
 assert(init_state_data(10,SEF_LU_STATE_EVAL,&src,&dst)==ENOMEM); empty();
 reset(); fail_copy=1;
 assert(init_state_data(10,SEF_LU_STATE_EVAL,&src,&dst)==EIO); empty();
 reset(); src.ipcf_els_size--;
 assert(init_state_data(10,SEF_LU_STATE_EVAL,&src,&dst)==E2BIG); empty();
 reset(); fail_alloc=2;
 assert(init_state_data(10,SEF_LU_STATE_EVAL,&src,&dst)==ENOMEM); empty();
 for(unsigned n=2;n<=3;++n) {
  reset(); fail_copy=n;
  assert(init_state_data(10,SEF_LU_STATE_EVAL,&src,&dst)==EIO); empty();
 }
 reset(); fail_copy=2;
 assert(init_state_data(10,0,&src,&dst)==EIO); empty();
 reset(); src.eval_len=SIZE_MAX;
 assert(init_state_data(10,SEF_LU_STATE_EVAL,&src,&dst)==E2BIG);
 assert(!alloc_calls && !copies); empty();
 reset();
 assert(init_state_data(10,SEF_LU_STATE_EVAL,&src,&dst)==OK);
 assert(outstanding==2 && alloc_calls==2 && copies==3);
 assert(dst.size==sizeof(dst) && dst.eval_len==strlen(expression));
 assert(strcmp(dst.eval_addr,expression)==0);
 assert(dst.ipcf_els_size==sizeof(ipc_filter_el_t)*IPCF_MAX_ELEMENTS*2);
 for(size_t i=0;i<dst.ipcf_els_size;++i)
  assert(((unsigned char *)dst.ipcf_els)[i]==0);
 release();
 reset(); src.ipcf_els=NULL; src.ipcf_els_size=0;
 assert(init_state_data(10,SEF_LU_STATE_EVAL,&src,&dst)==OK);
 assert(outstanding==1 && dst.size==sizeof(dst));
 assert(!dst.ipcf_els && !dst.ipcf_els_size);
 assert(strcmp(dst.eval_addr,expression)==0); release();
 reset();
 assert(init_state_data(10,0,&src,&dst)==OK);
 assert(outstanding==1 && dst.size==sizeof(dst));
 assert(!dst.eval_addr && !dst.eval_len); release();
 reset(); src.ipcf_els=NULL; src.ipcf_els_size=0;
 assert(init_state_data(10,0,&src,&dst)==OK); empty();
 puts("PASS: actual RS state preparation keeps temporary ownership until success");
 return 0;
}
C
san=
case ${RS_STATE_UBSAN:-0} in
0);;
1) san='-fsanitize=undefined -fno-sanitize-recover=all';;
*) exit 2;;
esac
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror $san "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
