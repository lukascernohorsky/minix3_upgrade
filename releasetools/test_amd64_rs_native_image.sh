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
#include <stdlib.h>
#include <limits.h>
#define ARG_MAX 16384
#define ENOMEM (-12)
#define E2BIG (-7)
typedef uintptr_t vir_bytes;
typedef uintptr_t minix_stack_ptr_t;
struct rs_exec_frame { char *bytes; size_t len; vir_bytes ps_str; };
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
struct rprocpub { unsigned sys_flags; int endpoint,in_use; char label[32],proc_name[32]; };
struct rproc {
    struct rprocpub *r_pub;
    struct rproc *r_old_rp,*r_prev_rp;
    int r_flags,r_uid,r_pid,r_check_tm,r_alive_tm,r_stop_tm,r_backoff;
    char r_cmd[32];
    char *r_exec;
    char *r_argv[2];
    size_t r_exec_len;
    struct priv r_priv;
};
static struct rproc *rproc_ptr[8];
static char bytes[]="ordinary", retained[]="retained";
static int rs_verbose, read_result, validate_result, fork_result, privilege_result, schedule_result;
static unsigned reads, validations, releases, slot_frees, forks, privileges, schedules, cleanups, pins;
static unsigned frame_allocs, frame_frees, alloc_attempts, execs, builds;
static int build_result, alloc_fail, exec_result, pin_result, getpriv_result;
static size_t required_capacity;
static char *prepared;
static void *frame_malloc(size_t n)
{ if (++alloc_attempts==(unsigned)alloc_fail) return NULL; ++frame_allocs; return malloc(n); }
static void frame_free(void *p)
{ if (p) ++frame_frees; free(p); }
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
static int actual_prepare(char *,size_t,char **,char **,struct rs_exec_frame *);
static int rs_native_prepare_exec(char *p,size_t n,char **argv,char **envp,struct rs_exec_frame *frame)
{
    validations++;
    int r=actual_prepare(p,n,argv,envp,frame);
    if (r==OK) prepared=frame->bytes;
    return r;
}
static void free_slot(struct rproc *rp)
{
    /* Inert slot release; actual retained-copy cleanup is independently
     * covered by the RS ownership and service-lifecycle tests. */
    assert(!rp->r_pub->in_use); slot_frees++;
}
static pid_t srv_fork_endpoint(int uid,int gid,int *ep)
{
    assert(uid==1001 && gid==0 && validations==1 && prepared && frame_allocs==frame_frees+1);
    forks++; if (fork_result<=0) return fork_result;
    *ep=4; return fork_result;
}
static int getticks(void){return 1;}
static const char *srv_to_string(struct rproc *rp){return rp->r_cmd;}
static int sys_privctl(int ep,int call,struct priv *p)
{assert(ep==4 && call==SYS_PRIV_SET_SYS && p);privileges++;return privilege_result;}
static int sys_getpriv(struct priv *p,int ep)
{assert(p && ep==4);return getpriv_result;}
static int sched_init_proc(struct rproc *rp)
{assert(rp && rp->r_pub->in_use);schedules++;return schedule_result;}
static void cleanup_service(struct rproc *rp)
{assert(rp->r_pub->in_use && rproc_ptr[4]==rp);cleanups++;}
static int vm_memctl(int ep,int call,int a,int b)
{assert(ep==RS_PROC_NR && call==VM_RS_MEM_PIN && !a && !b);pins++;return pin_result;}
/* The real pure preflight wrapper is also extracted below. Its parser
 * double records inputs and fills the plan, without any real image load. */
#define DEFAULT_STACK_LIMIT 8192
struct exec_info { char *hdr; size_t hdr_len; off_t filesize; uintptr_t stack_high; size_t stack_size; };
struct libexec_native_image_plan { vir_bytes stack_low,stack_high; unsigned char bytes[128]; };
static unsigned parse_calls;

static uintptr_t minix_get_user_sp(void){return 0x80000000u;}
static int libexec_native_prepare_image(const struct exec_info *e,struct libexec_native_image_plan *plan)
{
    assert((e->hdr==bytes && e->hdr_len==sizeof bytes)||(e->hdr==retained && e->hdr_len==sizeof retained));
    assert(e->filesize==(off_t)e->hdr_len);
    assert(e->stack_high==0x80000000u && e->stack_size==DEFAULT_STACK_LIMIT);
    for(size_t i=0;i<sizeof(plan->bytes);i++) assert(!plan->bytes[i]);
    assert(!plan->stack_low&&!plan->stack_high);
    memset(plan->bytes,0x7f,sizeof plan->bytes);
    plan->stack_high=0x80000000u; plan->stack_low=plan->stack_high-DEFAULT_STACK_LIMIT;
    parse_calls++;return validate_result;
}
static int minix_stack_build_at(char **argv,char **envp,vir_bytes low,vir_bytes high,
    char *buf,size_t cap,minix_stack_ptr_t *sp,size_t *len,vir_bytes *ps)
{
    (void)envp;
    assert(argv && argv[0] && high==0x80000000u && low==high-DEFAULT_STACK_LIMIT);
    assert(cap<=DEFAULT_STACK_LIMIT && buf); builds++;
    if (build_result) return build_result;
    if(cap<required_capacity) return -E2BIG;
    *len=64; *sp=high-*len; *ps=*sp+32; memset(buf,0x5a,*len); return 0;
}
static int do_exec(int ep,char *data,size_t sz,char *program,char *frame,int len,vir_bytes ps)
{
    assert(ep==4 && ((data==bytes && sz==sizeof bytes)||(data==retained && sz==sizeof retained)));
    assert(program && frame==prepared && len==64 && ps==0x7fffffe0u && frame[0]==0x5a);
    execs++; return exec_result;
}
C
# Compile actual native preparation/release/exec wrappers. The existing
# native-stack test independently exercises the real libc stack builder.
printf '%s\n' '#define malloc frame_malloc' '#define free frame_free' '#define rs_native_prepare_exec actual_prepare' >> "$tmp/test.c"
for spec in rs_native_release_frame:void rs_native_prepare_exec:int rs_native_exec_prepared:int; do
    name=${spec%:*}; ret=${spec#*:}
    awk -v n="$name" -v ret="$ret" '$0 ~ "^" n "\\(" {print ret;p=1;c++} p{print} p&&/^}/{exit} END{if(c!=1)exit 1}' "$root/minix/servers/rs/exec.c" >> "$tmp/test.c"
done
printf '%s\n' '#undef rs_native_prepare_exec' '#undef malloc' '#undef free' >> "$tmp/test.c"
for spec in release_native_service_image:void prepare_native_service_image:int; do
    name=${spec%:*}; ret=${spec#*:}
    awk -v n="$name" -v ret="$ret" '$0 ~ "^" n "\\(" {print "static " ret;p=1;c++} p{print} p&&/^}/{exit} END{if(c!=1)exit 1}' "$root/minix/servers/rs/manager.c" >> "$tmp/test.c"
done
# Stop after the exec and RS memory pinning checks. The host test never
# invokes real fork, IPC, privilege operations, or a target service.
awk '/^int create_service\(/ {p=1;n++} /^  \/\* A normal start publishes its endpoint/ {if(p){print "  (void)publish_pending; (void)environ; return OK;\n}";p=0;exit}} p{print} END{if(n!=1)exit 1}' "$root/minix/servers/rs/manager.c" >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
static struct rprocpub pub;
static struct rproc rp;
static void reset(int copy)
{
    memset(&pub,0,sizeof pub);memset(&rp,0,sizeof rp);
    memset(rproc_ptr,0,sizeof rproc_ptr);rp.r_pub=&pub;rp.r_uid=1001;
    strcpy(rp.r_cmd,"/service/ordinary");rp.r_argv[0]=rp.r_cmd;
    if (copy){pub.sys_flags=SF_USE_COPY;rp.r_exec=retained;rp.r_exec_len=sizeof retained;}
    read_result=validate_result=privilege_result=schedule_result=OK;fork_result=ENOTSUP;
    assert(frame_allocs==frame_frees);
    reads=validations=releases=slot_frees=forks=privileges=schedules=cleanups=pins=0;
    frame_allocs=frame_frees=alloc_attempts=execs=builds=0;
    build_result=alloc_fail=exec_result=pin_result=getpriv_result=0;required_capacity=64;prepared=NULL;
}
static void refused(int status)
{
    assert(create_service(&rp,TRUE)==status);
    assert(!pub.in_use&&!rproc_ptr[4]&&slot_frees==1);
    assert(!privileges&&!schedules&&!cleanups&&!pins&&!execs&&frame_allocs==frame_frees);
}
int main(void)
{
    struct rs_exec_frame f={0};
    char *av[]={"fixture",NULL};
    validate_result=ENOEXEC;
    assert(actual_prepare(NULL,0,av,NULL,&f)==EINVAL && !parse_calls);
    assert(actual_prepare(bytes,sizeof bytes,av,NULL,&f)==ENOEXEC && parse_calls==1 && !frame_allocs);
    validate_result=OK;
    assert(actual_prepare(bytes,sizeof bytes,av,NULL,&f)==OK && parse_calls==2);
    assert(actual_prepare(bytes,sizeof bytes,av,NULL,&f)==EINVAL && parse_calls==2);
    rs_native_release_frame(&f);rs_native_release_frame(&f);
    assert(!f.bytes&&!f.len&&!f.ps_str&&frame_allocs==frame_frees);
    reset(0);pub.sys_flags=SF_NEED_REPL;refused(EPERM);assert(!reads&&!validations&&!forks&&!releases);
    reset(0);pub.sys_flags=SF_NEED_COPY;refused(EPERM);assert(!reads&&!validations&&!forks&&!releases);
    reset(0);rp.r_cmd[0]=0;refused(EPERM);assert(!reads&&!validations&&!forks&&!releases);
    reset(0);read_result=EIO;refused(EIO);assert(reads==1&&!validations&&!forks&&!releases);
    reset(0);validate_result=ENOEXEC;refused(ENOEXEC);assert(reads==1&&validations==1&&!forks&&releases==1&&!rp.r_exec);
    reset(0);alloc_fail=1;refused(ENOMEM);assert(!forks&&releases==1&&!builds);
    reset(0);required_capacity=DEFAULT_STACK_LIMIT;alloc_fail=2;refused(ENOMEM);assert(!forks&&releases==1&&builds==1&&frame_allocs==1);
    reset(0);build_result=-EINVAL;refused(EINVAL);assert(!forks&&releases==1&&builds==1);
    reset(0);required_capacity=DEFAULT_STACK_LIMIT+1;refused(E2BIG);assert(!forks&&releases==1&&builds==2);
    reset(0);required_capacity=DEFAULT_STACK_LIMIT;refused(ENOTSUP);assert(forks==1&&builds==2&&frame_allocs==2);
    reset(0);refused(ENOTSUP);assert(reads==1&&validations==1&&forks==1&&releases==1&&!rp.r_exec);
    reset(0);fork_result=0;refused(EIO);assert(forks==1&&releases==1&&!rp.r_exec);
    reset(1);validate_result=ENOEXEC;refused(ENOEXEC);assert(!reads&&validations==1&&!forks&&!releases&&rp.r_exec==retained);
    reset(1);refused(ENOTSUP);assert(!reads&&validations==1&&forks==1&&!releases&&rp.r_exec==retained);
    reset(0);fork_result=77;privilege_result=EIO;
    assert(create_service(&rp,TRUE)==EIO&&pub.in_use&&rproc_ptr[4]==&rp);
    assert(releases==1&&!rp.r_exec&&privileges==1&&!schedules&&cleanups==1&&pins==1&&!slot_frees);
    reset(0);fork_result=77;getpriv_result=EIO;
    assert(create_service(&rp,TRUE)==EIO&&privileges==1&&!schedules&&cleanups==1&&pins==1&&frame_allocs==frame_frees&&releases==1);
    reset(0);fork_result=77;schedule_result=EIO;
    assert(create_service(&rp,TRUE)==EIO&&pub.in_use&&rproc_ptr[4]==&rp);
    assert(releases==1&&!rp.r_exec&&privileges==1&&schedules==1&&cleanups==1&&pins==1&&!slot_frees);
    reset(1);fork_result=77;schedule_result=EIO;
    assert(create_service(&rp,TRUE)==EIO&&pub.in_use&&rproc_ptr[4]==&rp);
    assert(!releases&&rp.r_exec==retained&&cleanups==1&&pins==1);
    reset(0);fork_result=77;exec_result=ENOEXEC;
    assert(create_service(&rp,TRUE)==ENOEXEC&&execs==1&&cleanups==1&&pins==1&&releases==1);
    assert(frame_allocs==frame_frees&&!rp.r_exec);
    reset(0);fork_result=77;pin_result=EIO;
    assert(create_service(&rp,TRUE)==EIO&&execs==1&&cleanups==1&&pins==1&&releases==1);
    assert(frame_allocs==frame_frees&&!rp.r_exec);
    reset(1);fork_result=77;
    assert(create_service(&rp,TRUE)==OK&&execs==1&&!cleanups&&pins==1&&!releases);
    assert(frame_allocs==frame_frees&&rp.r_exec==retained);
    puts("PASS: actual AMD64 RS image and bounded frame preparation before fork; exact frame consumed and allocation released on refusal/setup/exec/pin failure");
    return 0;
}
C
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror ${RS_NATIVE_IMAGE_TEST_CFLAGS:-} "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
