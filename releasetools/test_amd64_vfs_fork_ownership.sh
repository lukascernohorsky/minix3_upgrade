#!/bin/sh
# Actual native VFS fork ownership on valid ordinary file/vnode records.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <limits.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
typedef int endpoint_t, pid_t, mutex_t;
#define NR_PROCS 4
#define OPEN_MAX 8
#define PID_FREE 0
#define FP_NOFLAGS 0
#define FP_BLOCKED_ON_NONE 0
#define _ENDPOINT_P(x) (x)
struct filp { int filp_count; };
struct vnode { int v_ref_count; };
struct fproc {
 unsigned fp_flags;
 pid_t fp_pid; endpoint_t fp_endpoint;
 struct vnode *fp_rd,*fp_wd;
 struct filp *fp_filp[OPEN_MAX];
 unsigned fp_cloexec_set;
 int fp_tty,fp_blocked_on;
 union { int fd; unsigned char bytes[16]; } fp_u;
 unsigned fp_realuid,fp_effuid,fp_realgid,fp_effgid,fp_umask;
 mutex_t fp_lock;
 void *fp_worker;
 void (*fp_func)(void);
 struct { unsigned char bytes[64]; } fp_msg,fp_pm_msg;
 char fp_name[16];
};
static struct fproc fproc[NR_PROCS], saved_parent, saved_child;
static struct filp files[3];
static struct vnode dirs[2];
static unsigned dup_calls;
static int expected_a,expected_b;
static void panic(const char *msg, ...) { (void)msg; abort(); }
static void okendpt(endpoint_t ep,int *slot) {
 assert(ep==1 && fproc[1].fp_endpoint==ep); *slot=1;
}
static void dup_vnode(struct vnode *vp) {
 assert(vp==&dirs[0] || vp==&dirs[1]);
 /* The acquired descriptor references are already present, but the
  * child slot is still unpublished during every directory increment. */
 assert(files[0].filp_count==expected_a && files[1].filp_count==expected_b);
 assert(memcmp(&fproc[2],&saved_child,sizeof(saved_child))==0);
 ++vp->v_ref_count; ++dup_calls;
}
C
awk '/^void pm_fork\(/ {p=1;n++} p{print} p&&/^}/{exit} END{if(n!=1)exit 1}' "$root/minix/servers/vfs/misc.c" >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
static void reset(int scenario) {
 memset(fproc,0,sizeof(fproc));
 memset(files,0,sizeof(files)); memset(dirs,0,sizeof(dirs));
 struct fproc *p=&fproc[1];
 p->fp_pid=44; p->fp_endpoint=1; p->fp_lock=11;
 p->fp_flags=4; p->fp_cloexec_set=5; p->fp_tty=23;
 p->fp_realuid=p->fp_effuid=p->fp_realgid=p->fp_effgid=1001;
 p->fp_umask=022; strcpy(p->fp_name,"ordinary");
 /* Completed messages may retain bytes even though worker is idle. */
 memset(&p->fp_msg,0x5a,sizeof(p->fp_msg));
 memset(&p->fp_pm_msg,0xa5,sizeof(p->fp_pm_msg));
 p->fp_u.fd=3;
 files[0].filp_count=4;files[1].filp_count=4;
 p->fp_filp[0]=&files[0]; p->fp_filp[2]=&files[0];
 p->fp_filp[3]=&files[1];
 if(scenario==1) p->fp_filp[4]=&files[0];
 expected_a=6+(scenario==1); expected_b=5;
 dirs[0].v_ref_count=3; dirs[1].v_ref_count=4;
 if(scenario==0) { p->fp_rd=&dirs[0]; p->fp_wd=&dirs[1]; }
 if(scenario==1) { p->fp_rd=&dirs[0]; p->fp_wd=&dirs[0]; }
 fproc[2].fp_lock=22; fproc[2].fp_endpoint=-1;
 memcpy(&saved_parent,p,sizeof(saved_parent));
 memcpy(&saved_child,&fproc[2],sizeof(saved_child));dup_calls=0;
}
static void zeros(const void *p,size_t n) {
 const unsigned char *b=p;
 for(size_t i=0;i<n;++i) assert(!b[i]);
}
int main(void) {
 for(int scenario=0;scenario<3;++scenario) {
  reset(scenario); pm_fork(1,2,55);
  struct fproc *p=&fproc[1],*c=&fproc[2];
  assert(memcmp(p,&saved_parent,sizeof(*p))==0);
  assert(c->fp_pid==55 && c->fp_endpoint==2 && c->fp_lock==22);
  assert(!c->fp_flags && !c->fp_worker && !c->fp_func && !c->fp_blocked_on);
  assert(c->fp_cloexec_set==p->fp_cloexec_set && c->fp_tty==p->fp_tty);
  assert(c->fp_realuid==1001 && c->fp_effuid==1001 && c->fp_realgid==1001 && c->fp_effgid==1001);
  assert(c->fp_umask==022 && !strcmp(c->fp_name,"ordinary"));
  assert(memcmp(c->fp_filp,p->fp_filp,sizeof(c->fp_filp))==0);
  assert(c->fp_rd==p->fp_rd && c->fp_wd==p->fp_wd);
  assert(files[0].filp_count==expected_a && files[1].filp_count==expected_b);
  assert(dirs[0].v_ref_count==3+(scenario==0?1:scenario==1?2:0));
  assert(dirs[1].v_ref_count==4+(scenario==0));
  assert(dup_calls==(scenario==2?0:2));
  zeros(&c->fp_msg,sizeof(c->fp_msg));zeros(&c->fp_pm_msg,sizeof(c->fp_pm_msg));
  zeros(&c->fp_u,sizeof(c->fp_u));
 }
 puts("PASS: actual native VFS fork acquires valid inherited references before child publication");
 return 0;
}
C
san=
case ${VFS_FORK_UBSAN:-0} in
0);;
1) san='-fsanitize=undefined -fno-sanitize-recover=all';;
*) exit 2;;
esac
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror $san "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
