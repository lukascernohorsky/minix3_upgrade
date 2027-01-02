#!/bin/sh
# Real RS VFS barrier/device publication functions, injected IPC outcomes.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
san=
case ${RS_PUBLICATION_UBSAN:-0} in
0);;
1) san="-fsanitize=undefined -fno-sanitize-recover=all";;
*) exit 2;;
esac
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#define OK 0
#undef EIO
#define EIO (-5)
#undef EPROTO
#define EPROTO (-96)
#define DEVMAN_BIND 8
#define DEVMAN_UNBIND 9
#define DEVMAN_REPLY 7
#define DSF_OVERWRITE 1
#define USE_PCI 1
typedef int endpoint_t;
typedef struct {int m_type; long DEVMAN_ENDPOINT,DEVMAN_DEVICE_ID,DEVMAN_RESULT;} message;
struct rs_pci {int rsp_nr_device, rsp_nr_class; char rsp_label[16]; endpoint_t rsp_endpoint;};
struct rprocpub {char label[16]; endpoint_t endpoint; int dev_nr,nr_domain,domain[2],devman_id; struct rs_pci pci_acl;};
struct rproc {struct rprocpub *r_pub;};
static int rs_verbose, shutting_down;
static int ds_publish_status, ds_delete_status, ds_lookup_status, barrier_status, map_status;
static int pci_set_status, pci_del_status, transport, reply_type, calls, maps, kills, acl_calls;
static long device_status;
static int binds,unbinds,published,barriers,ds_deletes,pci_deletes;
static int setuid(int uid) {assert(uid==0 && published);barriers++;if(barrier_status){errno=barrier_status;return -1;}return 0;}
static int ds_retrieve_label_endpt(const char *s,endpoint_t *ep) {assert(!strcmp(s,"devman"));*ep=11;return ds_lookup_status;}
static int ipc_sendrec(int ep,message *m) {
    assert(ep==11 && m->DEVMAN_ENDPOINT==42 && m->DEVMAN_DEVICE_ID==7 && !m->DEVMAN_RESULT);
    assert(m->m_type==DEVMAN_BIND || m->m_type==DEVMAN_UNBIND);
    calls++; if(m->m_type==DEVMAN_BIND)binds++;else unbinds++;
    if(transport)return transport;
    m->m_type=reply_type; m->DEVMAN_RESULT=device_status; return OK;
}
static int ds_publish_label(const char *s,endpoint_t ep,int flags) {assert(!strcmp(s,"test")&&ep==42&&flags==DSF_OVERWRITE);if(!ds_publish_status)published=1;return ds_publish_status;}
static int ds_delete_label(const char *s) {assert(!strcmp(s,"test"));ds_deletes++;return ds_delete_status;}
static int mapdriver(const char *s,int dev,int *domains,int n) {assert(!strcmp(s,"test")&&dev==5&&domains&&n==0);maps++;return map_status;}
static int pci_set_acl(struct rs_pci *p) {assert(p->rsp_endpoint==42&&!strcmp(p->rsp_label,"test"));acl_calls++;return pci_set_status;}
static int pci_del_acl(endpoint_t ep) {assert(ep==42);pci_deletes++;return pci_del_status;}
static int kill_service(struct rproc *rp,const char *s,int r) {assert(rp&&s&&r!=OK);kills++;return r;}
static const char *srv_to_string(struct rproc *rp) {assert(rp);return "test";}
C
awk '/^sync_vfs_fork\(void\)/{print "static int";p=1} /^device_manager_request\(/{print "static int";p=1} /^int publish_service\(rp\)/{p=1} /^int unpublish_service\(rp\)/{p=1} p{print} p&&/^}/{p=0;n++} END{if(n!=4)exit 1}' minix/servers/rs/manager.c >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static struct rprocpub pub={.label="test",.endpoint=42,.dev_nr=5,.devman_id=7,.pci_acl={.rsp_nr_device=1}};
static struct rproc rp={&pub};
static void reset(void) {
    ds_publish_status=ds_delete_status=ds_lookup_status=barrier_status=map_status=0;
    pci_set_status=pci_del_status=transport=device_status=0;
    calls=maps=kills=acl_calls=binds=unbinds=published=barriers=ds_deletes=pci_deletes=0;
    shutting_down=0;reply_type=DEVMAN_REPLY;
}
int main(void) {
    reset(); assert(publish_service(&rp)==OK && maps==1 && acl_calls==1 && binds==1 && barriers==1 && !kills);
    reset(); ds_publish_status=-EACCES; assert(publish_service(&rp)==-EACCES && kills==1 && !maps && !acl_calls && !calls);
    reset(); barrier_status=EBUSY;
    assert(publish_service(&rp)==-EBUSY && barriers==1 && kills==1 && !maps && !acl_calls && !calls);
    reset(); map_status=-EBUSY; assert(publish_service(&rp)==-EBUSY && kills==1 && !acl_calls && !calls);
    reset(); pci_set_status=-EPERM; assert(publish_service(&rp)==-EPERM && kills==1 && !calls);
    reset(); ds_lookup_status=-ENOENT; assert(publish_service(&rp)==-ENOENT && kills==1 && !calls);
    reset(); transport=-EINTR; assert(publish_service(&rp)==-EINTR && kills==1 && binds==1);
    reset(); device_status=-ENODEV; assert(publish_service(&rp)==-ENODEV && kills==1 && binds==1);
    reset(); device_status=EACCES; assert(publish_service(&rp)==-EACCES && kills==1);
    reset(); reply_type=DEVMAN_BIND; assert(publish_service(&rp)==EPROTO && kills==1);
#if LONG_MAX > INT_MAX
    reset(); device_status=(long)INT_MAX+1; assert(publish_service(&rp)==EPROTO && kills==1);
#endif
    reset(); pub.dev_nr=0; assert(publish_service(&rp)==OK && barriers==1 && !maps);pub.dev_nr=5;
    reset(); assert(unpublish_service(&rp)==OK && unbinds==1);
    reset(); device_status=-ENODEV;assert(unpublish_service(&rp)==-ENODEV && unbinds==1);
    reset(); ds_lookup_status=-ENOENT;assert(unpublish_service(&rp)==-ENOENT && !calls);
    reset(); ds_delete_status=-EACCES;device_status=-ENODEV;assert(unpublish_service(&rp)==-EACCES);
    /* Distinct ordinary cleanup errors must not overwrite an earlier failure;
     * every independent withdrawal still runs. */
    for (unsigned failures=0; failures<8; ++failures) {
        reset();
        ds_delete_status=(failures&1)?-EACCES:0;
        pci_del_status=(failures&2)?-EBUSY:0;
        device_status=(failures&4)?-ENODEV:0;
        int expected=ds_delete_status?ds_delete_status:
            pci_del_status?pci_del_status:(int)device_status;
        assert(unpublish_service(&rp)==expected);
        assert(ds_deletes==1 && pci_deletes==1 && unbinds==1);
    }
    /* Preserve the existing shutdown policy; device failure remains visible. */
    reset(); shutting_down=1; ds_delete_status=-EACCES; pci_del_status=-EBUSY;
    assert(unpublish_service(&rp)==OK && ds_deletes==1 && pci_deletes==1 && unbinds==1);
    reset(); shutting_down=1; ds_delete_status=-EACCES; pci_del_status=-EBUSY; device_status=-ENODEV;
    assert(unpublish_service(&rp)==-ENODEV && ds_deletes==1 && pci_deletes==1 && unbinds==1);
    rs_verbose=1;
    reset(); ds_delete_status=-EACCES;
    assert(unpublish_service(&rp)==-EACCES);
    reset(); assert(unpublish_service(&rp)==OK);
    puts("PASS: actual RS publication waits for VFS and propagates PCI, transport, device and unpublish errors");
}
C
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror $san "$work/test.c" -o "$work/test"
"$work/test" > "$work/output"
cat "$work/output"
test "$(grep -c '^RS: test unpublished$' "$work/output")" -eq 1
