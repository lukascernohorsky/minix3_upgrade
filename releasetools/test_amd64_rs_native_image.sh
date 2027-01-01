#!/bin/sh
# Actual AMD64 RS image ownership/pre-fork code against inert local records.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include <stddef.h>
#include <sys/types.h>
#define OK 0
#define EPERM (-1)
#define EIO (-5)
#define EINVAL (-22)
#define ENOEXEC (-8)
#define ENOTSUP (-86)
#define SF_USE_COPY 1
#define SF_NEED_REPL 2
#define SF_NEED_COPY 4
#define RS_TERMINATED 8
#define RS_IN_USE 16
#define TRUE 1
#define RS_PROC_NR 2
#define SYS_PRIV_SET_SYS 42
#define VM_RS_MEM_PIN 43
#define _ENDPOINT_P(x) (x)
struct priv { int marker; };
struct rprocpub { unsigned sys_flags; int endpoint,in_use; char label[32]; };
struct rproc {
    struct rprocpub *r_pub;
    struct rproc *r_old_rp,*r_prev_rp;
    int r_flags,r_uid,r_pid,r_check_tm,r_alive_tm,r_stop_tm,r_backoff;
    char r_cmd[32];
    char *r_exec;
    size_t r_exec_len;
    struct priv r_priv;
};
static struct rproc *rproc_ptr[8];
static char bytes[]="ordinary", retained[]="retained";
static int rs_verbose, read_result, validate_result, fork_result, privilege_result, schedule_result;
static unsigned reads, validations, releases, slot_frees, forks, privileges, schedules, cleanups, pins;
static int read_exec(struct rproc *rp)
{
    reads++;
    if (read_result!=OK) return read_result;
    assert(!rp->r_exec && !rp->r_exec_len);
    rp->r_exec=bytes; rp->r_exec_len=sizeof bytes;
    return OK;
}
static void free_exec(struct rproc *rp)
{
    /* The temporary owner is the only object this helper can release. */
    assert(rp->r_exec==bytes && rp->r_exec_len==sizeof bytes);
    releases++; rp->r_exec=NULL; rp->r_exec_len=0;
}
static int rs_native_preflight_exec(char *p,size_t n)
{
    validations++;
    assert((p==bytes && n==sizeof bytes)||(p==retained && n==sizeof retained));
    return validate_result;
}
static void free_slot(struct rproc *rp)
{
    /* Inert slot release; actual retained-copy cleanup is independently
     * covered by the RS ownership and service-lifecycle tests. */
    assert(!rp->r_pub->in_use); slot_frees++;
}
static pid_t srv_fork_endpoint(int uid,int gid,int *ep)
{
    assert(uid==1001 && gid==0 && validations==1);
    forks++; if (fork_result<=0) return fork_result;
    *ep=4; return fork_result;
}
static int getticks(void){return 1;}
static int sys_privctl(int ep,int call,struct priv *p)
{assert(ep==4 && call==SYS_PRIV_SET_SYS && p);privileges++;return privilege_result;}
static int sys_getpriv(struct priv *p,int ep)
{assert(p && ep==4);return OK;}
static int sched_init_proc(struct rproc *rp)
{assert(rp && rp->r_pub->in_use);schedules++;return schedule_result;}
static void cleanup_service(struct rproc *rp)
{assert(rp->r_pub->in_use && rproc_ptr[4]==rp);cleanups++;}
static int vm_memctl(int ep,int call,int a,int b)
{assert(ep==RS_PROC_NR && call==VM_RS_MEM_PIN && !a && !b);pins++;return OK;}
/* The real pure preflight wrapper is also extracted below. Its parser
 * double records inputs and fills the plan, without any real image load. */
#define DEFAULT_STACK_LIMIT 8192
struct exec_info { char *hdr; size_t hdr_len; off_t filesize; uintptr_t stack_high; size_t stack_size; };
struct libexec_native_image_plan { unsigned char bytes[128]; };
static unsigned parse_calls;
static int parse_result;
static uintptr_t minix_get_user_sp(void){return 0x80000000u;}
static int libexec_native_prepare_image(const struct exec_info *e,struct libexec_native_image_plan *plan)
{
    assert(e->hdr==bytes && e->hdr_len==sizeof bytes && e->filesize==(off_t)sizeof bytes);
    assert(e->stack_high==0x80000000u && e->stack_size==DEFAULT_STACK_LIMIT);
    for(size_t i=0;i<sizeof(plan->bytes);i++) assert(!plan->bytes[i]);
    memset(plan->bytes,0x7f,sizeof plan->bytes);parse_calls++;return parse_result;
}
C
# Compile the actual pure wrapper separately from the ownership double.
printf '%s\n' '#define rs_native_preflight_exec actual_preflight_wrapper' >> "$tmp/test.c"
awk '/^rs_native_preflight_exec\(/ {print "int";p=1;n++} p{print} p&&/^}/{exit} END{if(n!=1)exit 1}' "$root/minix/servers/rs/exec.c" >> "$tmp/test.c"
printf '%s\n' '#undef rs_native_preflight_exec' >> "$tmp/test.c"
for spec in release_native_service_image:void prepare_native_service_image:int; do
    name=${spec%:*}; ret=${spec#*:}
    awk -v n="$name" -v ret="$ret" '$0 ~ "^" n "\\(" {print "static " ret;p=1;c++} p{print} p&&/^}/{exit} END{if(c!=1)exit 1}' "$root/minix/servers/rs/manager.c" >> "$tmp/test.c"
done
# Stop after the first two simulated failure points. The host test never
# invokes real fork, IPC, privilege operations, or a target service.
awk '/^int create_service\(/ {p=1;n++} /^  \/\* Copy the executable image into the child process/ {if(p){print "  (void)publish_pending; (void)environ; return EIO;\n}";p=0;exit}} p{print} END{if(n!=1)exit 1}' "$root/minix/servers/rs/manager.c" >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
static struct rprocpub pub;
static struct rproc rp;
static void reset(int copy)
{
    memset(&pub,0,sizeof pub);memset(&rp,0,sizeof rp);
    memset(rproc_ptr,0,sizeof rproc_ptr);rp.r_pub=&pub;rp.r_uid=1001;
    strcpy(rp.r_cmd,"/service/ordinary");
    if (copy){pub.sys_flags=SF_USE_COPY;rp.r_exec=retained;rp.r_exec_len=sizeof retained;}
    read_result=validate_result=privilege_result=schedule_result=OK;fork_result=ENOTSUP;
    reads=validations=releases=slot_frees=forks=privileges=schedules=cleanups=pins=0;
}
static void refused(int status)
{
    assert(create_service(&rp,TRUE)==status);
    assert(!pub.in_use&&!rproc_ptr[4]&&slot_frees==1);
    assert(!privileges&&!schedules&&!cleanups&&!pins);
}
int main(void)
{
    parse_result=ENOEXEC;
    assert(actual_preflight_wrapper(NULL,0)==EINVAL && !parse_calls);
    assert(actual_preflight_wrapper(bytes,sizeof bytes)==ENOEXEC && parse_calls==1);
    parse_result=OK;
    assert(actual_preflight_wrapper(bytes,sizeof bytes)==OK && parse_calls==2);
    assert(actual_preflight_wrapper(bytes,sizeof bytes)==OK && parse_calls==3);
    reset(0);pub.sys_flags=SF_NEED_REPL;refused(EPERM);assert(!reads&&!validations&&!forks&&!releases);
    reset(0);pub.sys_flags=SF_NEED_COPY;refused(EPERM);assert(!reads&&!validations&&!forks&&!releases);
    reset(0);rp.r_cmd[0]=0;refused(EPERM);assert(!reads&&!validations&&!forks&&!releases);
    reset(0);read_result=EIO;refused(EIO);assert(reads==1&&!validations&&!forks&&!releases);
    reset(0);validate_result=ENOEXEC;refused(ENOEXEC);assert(reads==1&&validations==1&&!forks&&releases==1&&!rp.r_exec);
    reset(0);refused(ENOTSUP);assert(reads==1&&validations==1&&forks==1&&releases==1&&!rp.r_exec);
    reset(1);validate_result=ENOEXEC;refused(ENOEXEC);assert(!reads&&validations==1&&!forks&&!releases&&rp.r_exec==retained);
    reset(1);refused(ENOTSUP);assert(!reads&&validations==1&&forks==1&&!releases&&rp.r_exec==retained);
    reset(0);fork_result=77;privilege_result=EIO;
    assert(create_service(&rp,TRUE)==EIO&&pub.in_use&&rproc_ptr[4]==&rp);
    assert(releases==1&&!rp.r_exec&&privileges==1&&!schedules&&cleanups==1&&pins==1&&!slot_frees);
    reset(0);fork_result=77;schedule_result=EIO;
    assert(create_service(&rp,TRUE)==EIO&&pub.in_use&&rproc_ptr[4]==&rp);
    assert(releases==1&&!rp.r_exec&&privileges==1&&schedules==1&&cleanups==1&&pins==1&&!slot_frees);
    reset(1);fork_result=77;schedule_result=EIO;
    assert(create_service(&rp,TRUE)==EIO&&pub.in_use&&rproc_ptr[4]==&rp);
    assert(!releases&&rp.r_exec==retained&&cleanups==1&&pins==1);
    puts("PASS: actual AMD64 RS prepare-before-fork ordering and temporary ownership on refusal/setup failure");
    return 0;
}
C
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror ${RS_NATIVE_IMAGE_TEST_CFLAGS:-} "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
