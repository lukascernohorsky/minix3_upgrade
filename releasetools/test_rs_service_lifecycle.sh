#!/bin/sh
# Exercise the actual RS routines against inert PM/VM/registry boundaries.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
san=
case ${RS_LIFECYCLE_UBSAN:-0} in
0);;
1) san="-fsanitize=undefined -fno-sanitize-recover=all";;
*) exit 2;;
esac
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/types.h>
#include <sys/wait.h>
/* MINIX servers have negative errno constants; libc errno is positive. */
enum { INTERRUPTED = EINTR, NOCHILD = ECHILD, NOENT = ESRCH, BUSY = EBUSY };
#undef EINTR
#undef ESRCH
#define EINTR (-INTERRUPTED)
#define ESRCH (-NOENT)
#define OK 0
#define NR_SYS_PROCS 2
#define RS_IN_USE 1
#define RS_ACTIVE 2
#define RS_DEAD 4
#define RS_CLEANUP_SCRIPT 8
#define RS_CLEANUP_DETACH 16
#define RS_REINCARNATE 32
#define RS_UPDATING 64
#define RS_PREPARE_DONE 128
#define RS_INIT_DONE 256
#define RS_INIT_PENDING 512
#define SRV_IS_UPDATING(p) ((p)->r_flags & RS_UPDATING)
#define SYS_PRIV_DISALLOW 1
#define SYS_PRIV_CLEAR_IPC_REFS 2
struct rprocpub { int endpoint; };
struct rproc {
  struct rprocpub *r_pub;
  struct rproc *r_next_rp,*r_prev_rp,*r_new_rp,*r_old_rp;
  int r_flags,r_pid,r_scheduler;
};
static struct rprocpub pub[]={{2},{3}};
static struct rproc rproc[NR_SYS_PROCS];
static int rs_verbose, kill_result, kills, frees, replies, controls, stops;
static int scripts, detaches, updates;
static struct rproc *instance;
static const char *srv_to_string(struct rproc *p) { assert(p); return "test"; }
static int sys_privctl(int ep,int what,void *arg) {
  assert(ep==2 && (what==SYS_PRIV_DISALLOW || what==SYS_PRIV_CLEAR_IPC_REFS) && !arg);
  ++controls; return OK;
}
static void late_reply(struct rproc *p,int result) { assert(p && result==OK); ++replies; }
static int sched_stop(int sched,int ep) { assert(sched==4 && ep==2); ++stops; return OK; }
static int srv_kill(int pid,int sig) { assert(pid==42 && sig==SIGKILL); ++kills; return kill_result; }
static int run_script(struct rproc *p) { assert(p==&rproc[0]); ++scripts; return OK; }
static void detach_service(struct rproc *p) { assert(p==&rproc[0]); ++detaches; }
static void free_slot(struct rproc *p) { assert(p && (p->r_flags&RS_IN_USE)); ++frees; p->r_flags=0; p->r_pid=-1; }
static void get_service_instances(struct rproc *p,struct rproc ***out,int *n) {
  instance=p; *out=&instance; *n=1;
}
static void rupdate_clear_upds(void) { ++updates; }
static const struct { int pid,error; } events[] = {
  {-1,INTERRUPTED},{42,0},{-1,NOCHILD},{0,0},{-1,BUSY}
};
static unsigned event_index;
static pid_t test_waitpid(pid_t pid,int *status,int flags) {
  assert(pid==-1 && status && flags==WNOHANG);
  assert(event_index<sizeof(events)/sizeof(events[0]));
  errno=events[event_index].error; *status=0;
  return events[event_index++].pid;
}
#define waitpid test_waitpid
C
awk '/^void cleanup_service_debug\(/ {p=1} /^struct rproc\* lookup_slot_by_pid\(/ {p=1} p{print} p&&/^}/{p=0;n++} END{if(n!=2)exit 1}' "$root/minix/servers/rs/manager.c" >> "$tmp/test.c"
awk '/^void do_sigchld\(/ {p=1} p{print} p&&/^}/{p=0;n++} END{if(n!=1)exit 1}' "$root/minix/servers/rs/request.c" >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
static void reset(void) {
  rproc[0]=(struct rproc){.r_pub=&pub[0],.r_flags=RS_IN_USE|RS_ACTIVE,.r_pid=42,.r_scheduler=4};
  rproc[1]=(struct rproc){.r_pub=&pub[1],.r_flags=RS_IN_USE,.r_pid=0};
}
int main(void) {
  reset();
  assert(lookup_slot_by_pid(0)==NULL && lookup_slot_by_pid(-1)==NULL);
  assert(lookup_slot_by_pid(42)==&rproc[0]);
  cleanup_service_debug("test",1,&rproc[0]);
  assert(controls==2 && replies==1 && kills==0 && frees==0);
  assert((rproc[0].r_flags&RS_DEAD) && !(rproc[0].r_flags&RS_ACTIVE));
  kill_result=-BUSY;
  cleanup_service_debug("test",2,&rproc[0]);
  assert(kills==1 && frees==0 && lookup_slot_by_pid(42)==&rproc[0]);
  kill_result=OK;
  cleanup_service_debug("test",3,&rproc[0]);
  assert(kills==2 && frees==1 && lookup_slot_by_pid(42)==NULL);
  reset(); rproc[0].r_flags|=RS_DEAD; kill_result=ESRCH;
  cleanup_service_debug("test",4,&rproc[0]);
  assert(kills==3 && frees==2);
  reset(); rproc[0].r_flags|=RS_DEAD; rproc[0].r_pid=0;
  cleanup_service_debug("test",5,&rproc[0]);
  assert(kills==3 && frees==2);
  reset(); rproc[0].r_flags|=RS_UPDATING|RS_INIT_DONE;
  do_sigchld(); assert(event_index==3 && frees==3 && updates==1);
  do_sigchld(); assert(event_index==4 && frees==3);
  do_sigchld(); assert(event_index==5 && frees==3);
  assert(scripts==0 && detaches==0 && stops==4);
  /* Cleanup can be delayed while an independently owned relation is
   * replaced. Only remove the reciprocal links of this slot. */
  struct rproc other={0};
  reset();
  rproc[0].r_next_rp=rproc[0].r_prev_rp=rproc[0].r_new_rp=rproc[0].r_old_rp=&rproc[1];
  rproc[1].r_next_rp=rproc[1].r_prev_rp=rproc[1].r_new_rp=rproc[1].r_old_rp=&other;
  cleanup_service_debug("test",6,&rproc[0]);
  assert(!rproc[0].r_next_rp && !rproc[0].r_prev_rp && !rproc[0].r_new_rp && !rproc[0].r_old_rp);
  assert(rproc[1].r_next_rp==&other && rproc[1].r_prev_rp==&other &&
      rproc[1].r_new_rp==&other && rproc[1].r_old_rp==&other);
  reset();
  rproc[0].r_next_rp=rproc[0].r_prev_rp=rproc[0].r_new_rp=rproc[0].r_old_rp=&rproc[1];
  rproc[1].r_next_rp=rproc[1].r_prev_rp=rproc[1].r_new_rp=rproc[1].r_old_rp=&rproc[0];
  cleanup_service_debug("test",7,&rproc[0]);
  assert(!rproc[0].r_next_rp && !rproc[0].r_prev_rp && !rproc[0].r_new_rp && !rproc[0].r_old_rp);
  assert(!rproc[1].r_next_rp && !rproc[1].r_prev_rp && !rproc[1].r_new_rp && !rproc[1].r_old_rp);
  puts("PASS: actual RS cleanup retains live records after failed termination; SIGCHLD handles EINTR, ECHILD, no child and other errors");
  puts("PASS: actual RS deferred cleanup removes reciprocal links only");
  return 0;
}
C
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror $san "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
cat > "$tmp/exec.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/types.h>
#undef ARG_MAX
#define ARG_MAX 4096
#define OK 0
#define SELF (-1)
typedef uintptr_t vir_bytes;
typedef uintptr_t minix_stack_ptr_t;
struct ps_strings { int unused; };
struct exec_info { char *hdr; size_t hdr_len; int proc_e; };
static size_t requested_frame=64;
static char over;
static int alloc_fail,allocs,deallocs,execs,copies,exec_result;
static char image[64];
static void minix_stack_params(char *name,char **argv,char **envp,size_t *sz,char *overflow,int *argc,int *envc) {
  assert(name==argv[0] && envp==NULL);
  *sz=requested_frame; *overflow=over; *argc=1; *envc=0;
}
static void minix_stack_fill(char *name,int argc,char **argv,int envc,char **envp,size_t len,char *frame,minix_stack_ptr_t *vsp,struct ps_strings **psp) {
  assert(name==argv[0] && argc==1 && envc==0 && !envp && len==requested_frame);
  *vsp=0x2000; *psp=(struct ps_strings *)(frame+16);
}
static void *test_malloc(size_t n) { if(alloc_fail)return NULL; ++allocs; return malloc(n); }
static void test_free(void *p) { assert(p); ++deallocs; free(p); }
static int do_exec(int ep,char *data,size_t sz,char *program,char *frame,int len,vir_bytes ps) {
  assert(ep==2 && data==image && sz==sizeof(image) && program && frame && len==64 && ps==0x2010);
  ++execs; return exec_result;
}
static int sys_datacopy(int source,vir_bytes src,int dest,vir_bytes addr,size_t bytes) {
  assert(source==SELF && src==(vir_bytes)(image+8) && dest==2 && addr==0x1000 && bytes==16);
  ++copies; return OK;
}
#define malloc test_malloc
#define free test_free
C
awk '/^int srv_execve\(/ {p=1} /^static int read_seg\($/ {p=1} p{print} p&&/^}/{p=0;n++} END{if(n!=2)exit 1}' "$root/minix/servers/rs/exec.c" >> "$tmp/exec.c"
cat >> "$tmp/exec.c" <<'C'
int main(void) {
  char *args[]={"program",NULL};
  struct exec_info info={image,sizeof(image),2};
  assert(srv_execve(2,NULL,sizeof(image),args[0],args,NULL)==EINVAL);
  assert(srv_execve(2,image,0,args[0],args,NULL)==EINVAL);
  if (SIZE_MAX > INT64_MAX) assert(srv_execve(2,image,SIZE_MAX,args[0],args,NULL)==EINVAL);
  assert(srv_execve(2,image,sizeof(image),args[0],NULL,NULL)==EINVAL);
  over=1; assert(srv_execve(2,image,sizeof(image),args[0],args,NULL)==E2BIG);
  over=0; requested_frame=ARG_MAX+1;
  assert(srv_execve(2,image,sizeof(image),args[0],args,NULL)==E2BIG);
  requested_frame=64; alloc_fail=1;
  assert(srv_execve(2,image,sizeof(image),args[0],args,NULL)==ENOMEM);
  assert(!allocs && !execs && !deallocs);
  alloc_fail=0;
  assert(srv_execve(2,image,sizeof(image),args[0],args,NULL)==OK);
  exec_result=ENOEXEC;
  assert(srv_execve(2,image,sizeof(image),args[0],args,NULL)==ENOEXEC);
  assert(allocs==2 && execs==2 && deallocs==2);
  assert(read_seg(&info,-1,0x1000,1)==ENOEXEC);
  assert(read_seg(&info,INT64_MAX,0x1000,1)==ENOEXEC);
  assert(read_seg(&info,8,0x1000,SIZE_MAX)==ENOEXEC);
  assert(read_seg(&info,64,0x1000,0)==OK);
  assert(copies==0);
  assert(read_seg(&info,8,0x1000,16)==OK && copies==1);
  puts("PASS: actual RS exec frame validation and release on every loader outcome; checked segment bounds");
  return 0;
}
C
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror $san "$tmp/exec.c" -o "$tmp/exec"
"$tmp/exec"
