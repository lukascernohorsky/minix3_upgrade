#!/bin/sh
# Test actual RS staging with local strings and an inert copy stub. No live
# service, memory transfer, kernel call, or permission policy is exercised.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' 0
trap 'exit 1' HUP INT TERM
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#define OK 0
#define SELF 0
#define SF_CORE_SRV 1
typedef int endpoint_t;
typedef uintptr_t vir_bytes;
C
for h in minix/include/minix/rs.h minix/servers/rs/const.h; do
    awk '$1=="#define" && $2 ~ /^(RS_NR_CONTROL|RS_MAX_LABEL_LEN|MAX_COMMAND_LEN|MAX_SCRIPT_LEN|MAX_IPC_LIST)$/ {sub(/\/\*.*/, ""); print}' "$root/$h" >> "$tmp/test.c"
done
awk '/^struct rs_edit_input \{/ {p=1} p {print} p && /^};/ {p=0; found++} END{if(found!=1)exit 1}' "$root/minix/servers/rs/type.h" >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
struct rss_label { char *l_addr; size_t l_len; };
struct rs_start {
    char *rss_ipc, *rss_cmd, *rss_progname, *rss_script;
    size_t rss_ipclen, rss_cmdlen, rss_prognamelen, rss_scriptlen;
    int rss_nr_control;
    struct rss_label rss_control[RS_NR_CONTROL], rss_label;
};
struct rprocpub { char label[RS_MAX_LABEL_LEN]; int sys_flags; };
struct rproc { struct rprocpub *r_pub; };
static int calls, fail_at;
static int sys_datacopy(endpoint_t from, vir_bytes src, endpoint_t to,
    vir_bytes dst, size_t n)
{
    assert(from==42 && to==SELF);
    if (++calls==fail_at) return EIO;
    memcpy((void *)dst,(const void *)src,n);
    return OK;
}
static int copy_label(endpoint_t from,char *src,size_t len,char *dst,size_t cap)
{
    if (len>=cap) len=cap-1;
    int r=sys_datacopy(from,(vir_bytes)src,SELF,(vir_bytes)dst,len);
    if (!r) dst[len]=0;
    return r;
}
C
awk '/^int stage_edit_input\(/ {p=1} p {print} p && /^}/ {p=0; found++} END{if(found!=1)exit 1}' "$root/minix/servers/rs/manager.c" >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
int main(void)
{
    struct rprocpub pub={0};
    struct rproc rp={&pub};
    struct rs_edit_input in;
    struct rs_start cfg={.rss_ipc="ALL_SYS",.rss_ipclen=7,
      .rss_cmd="/service/test",.rss_cmdlen=13,.rss_progname="test",.rss_prognamelen=4,
      .rss_nr_control=1,.rss_control={{"sample",6}},.rss_label={"label",5},
      .rss_script="/script",.rss_scriptlen=7};
    struct rprocpub before=pub;
    for (fail_at=1;fail_at<=6;++fail_at) {
        calls=0;
        assert(stage_edit_input(&rp,&cfg,42,&in)==EIO);
        assert(calls==fail_at && !memcmp(&before,&pub,sizeof(pub)));
    }
    fail_at=0; calls=0;
    assert(stage_edit_input(&rp,&cfg,42,&in)==OK && calls==6);
    assert(!strcmp(in.ipc,"ALL_SYS") && !strcmp(in.cmd,"/service/test") &&
      !strcmp(in.progname,"test") && !strcmp(in.control[0],"sample") &&
      !strcmp(in.label,"label") && !strcmp(in.script,"/script"));
    strcpy(pub.label,"existing"); pub.sys_flags=SF_CORE_SRV; calls=0;
    assert(stage_edit_input(&rp,&cfg,42,&in)==OK && calls==4);
    assert(!in.label[0] && !in.script[0]);
    cfg.rss_cmd="relativepath!"; calls=0;
    assert(stage_edit_input(&rp,&cfg,42,&in)==EINVAL && calls==3);
    cfg.rss_ipclen=SIZE_MAX; calls=0;
    assert(stage_edit_input(&rp,&cfg,42,&in)==EINVAL && calls==0);
    puts("PASS: six independent transfer failures, complete staging and invalid metadata");
    return 0;
}
C
${CC:-cc} ${RS_STAGE_TEST_CFLAGS:-} -std=c17 -Wall -Wextra -Werror "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
# Verify the caller stages only after authorization, before scheduler stop.
awk '/^int do_edit\(message/ {p=1} p && /check_call_permission\(/ {a=NR} p && /stage_edit_input\(/ {b=NR} p && /sched_stop\(/ {c=NR} p && /edit_slot\(/ {d=NR} p && /^}/ {p=0} END {if(!a || !(a<b && b<c && c<d))exit 1}' "$root/minix/servers/rs/request.c"
echo 'PASS: existing authorization precedes staging; no live edit on failed read'
