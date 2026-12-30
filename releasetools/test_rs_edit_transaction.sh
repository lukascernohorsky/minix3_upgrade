#!/bin/sh
# Exercise actual RS edit control flow, with mock local records and inert
# functions. No service is stopped, granted access, or executed.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#define OK 0
#define RS_MAX_LABEL_LEN 16
#define RS_EDIT 1
#define SYS_PRIV_UPDATE_SYS 2
#define SYS_PROC 1
#define SF_USE_REPL 2
#define RST_SYS_PROC 1
struct priv { int s_flags; int local_value; };
struct rs_start { struct { char *l_addr; size_t l_len; } rss_label; };
struct rs_edit_input { int value; };
struct rprocpub { int endpoint, vm_call_mask[2], sys_flags; };
struct rproc { struct rprocpub *r_pub; struct priv r_priv; int r_scheduler; struct rproc *r_next_rp; };
typedef struct { int m_source; struct { char *addr; } m_rs_req; } message;
static int rs_verbose, fail_at, calls;
static struct rprocpub pub[2];
static struct rproc rp[2];
static struct rproc *selected;
static int step(void) { return ++calls==fail_at ? EIO : OK; }
static int copy_rs_start(int source,char *addr,struct rs_start *out) {
    assert(source==42); out->rss_label.l_addr=addr; out->rss_label.l_len=strlen(addr); return step();
}
static int copy_label(int source,char *src,size_t len,char *dst,size_t cap) {
    assert(source==42 && len<cap); memcpy(dst,src,len); dst[len]=0; return step();
}
static struct rproc *lookup_slot_by_label(const char *label) {
    if (step()!=OK) return NULL;
    if (!strcmp(label,"first")) return selected=&rp[0];
    if (!strcmp(label,"second")) return selected=&rp[1];
    return NULL;
}
static int check_call_permission(int source,int call,struct rproc *r) {
    assert(source==42 && call==RS_EDIT && r==selected); return step();
}
static int check_request(struct rs_start *r) { assert(r->rss_label.l_len); return step(); }
static int stage_edit_input(const struct rproc *r,const struct rs_start *cfg,int source,struct rs_edit_input *in) {
    assert(r==selected && source==42 && cfg->rss_label.l_len); in->value=8; return step();
}
static const char *srv_to_string(struct rproc *r) { (void)r; return "fixture"; }
static int sys_getpriv(struct priv *out,int ep) {
    assert(ep==selected->r_pub->endpoint);
    /* Even a failed provider may have filled part of its destination. */
    out->s_flags=SYS_PROC; out->local_value=77; return step();
}
static int sched_stop(int scheduler,int ep) {
    assert(scheduler==selected->r_scheduler && ep==selected->r_pub->endpoint);
    return step();
}
static int edit_slot(struct rproc *r,struct rs_start *cfg,const struct rs_edit_input *in) {
    assert(r==selected && cfg->rss_label.l_len && in->value==8);
    assert(r->r_priv.local_value==77); int rc=step(); if (!rc) r->r_priv.local_value=88; return rc;
}
static int sys_privctl(int ep,int call,struct priv *p) {
    assert(ep==selected->r_pub->endpoint && call==SYS_PRIV_UPDATE_SYS && p==&selected->r_priv);
    return step();
}
static int vm_set_priv(int ep,int *m,int sys) {
    assert(ep==selected->r_pub->endpoint && m==selected->r_pub->vm_call_mask && sys==1); return step();
}
static int sched_init_proc(struct rproc *r) { assert(r==selected); return step(); }
static void cleanup_service(struct rproc *r) { (void)r; assert(0); }
static int clone_service(struct rproc *r,int flags,int mode) { (void)r;(void)flags;(void)mode; assert(0); return EINVAL; }
C
awk '/^int do_edit\(message/ {p=1} p {print} p && /^}/ {p=0; found++} END{if(found!=1)exit 1}' "$root/minix/servers/rs/request.c" >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
static void reset(void) {
    memset(pub,0,sizeof(pub)); memset(rp,0,sizeof(rp));
    for (int i=0;i<2;++i) { pub[i].endpoint=10+i; rp[i].r_pub=&pub[i]; rp[i].r_priv.local_value=10+i; rp[i].r_scheduler=3; }
}
static int run(char *name,int fail) {
    message msg={.m_source=42,.m_rs_req={name}};
    calls=0; fail_at=fail; selected=NULL; return do_edit(&msg);
}
int main(void) {
    for (int fail=1;fail<=8;++fail) {
        reset(); int r=run("first",fail);
        assert(r==(fail==3?ESRCH:EIO) && calls==fail);
        assert(rp[0].r_priv.local_value==10 && rp[0].r_priv.s_flags==0);
        assert(rp[1].r_priv.local_value==11 && rp[1].r_priv.s_flags==0);
        assert(run("second",0)==OK && calls==12);
        assert(rp[0].r_priv.local_value==10 && rp[1].r_priv.local_value==88);
    }
    reset(); assert(run("first",0)==OK && calls==12);
    assert(run("second",7)==EIO && calls==7 && rp[1].r_priv.local_value==11);
    assert(rp[0].r_priv.local_value==88);
    assert(run("second",0)==OK && calls==12 && rp[1].r_priv.local_value==88);
    puts("PASS: eight pre-edit failure positions, independent consecutive records, failed snapshot and retry");
    return 0;
}
C
${CC:-cc} ${RS_EDIT_TEST_CFLAGS:-} -std=c17 -Wall -Wextra -Werror "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
