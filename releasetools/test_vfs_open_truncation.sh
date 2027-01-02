#!/bin/sh
# Actual VFS regular-file truncation and failed-open descriptor cleanup
# fragments, with inert ordinary vnode/filp and filesystem result stubs.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
awk '/case S_IFREG:/ {p=1;n++} p && /case S_IFDIR:/ {p=0;exit} p {print} END{if(n!=1)exit 1}' "$root/minix/servers/vfs/open.c" > "$work/regular.h"
awk '/\/\* If error, release inode\. \*\// {p=1;n++} p {print} p && /return\(r\);/ {p=0;exit} END{if(n!=1)exit 1}' "$root/minix/servers/vfs/open.c" > "$work/rollback.h"
awk '/^truncate_vnode\(struct vnode/ {print "static int";p=1;n++} p {print} p && /^}/ {p=0;exit} END{if(n!=1)exit 1}' "$root/minix/servers/vfs/link.c" > "$work/truncate.h"
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/select.h>
#include <sys/stat.h>
#include <sys/types.h>
#define OK 0
#define SUSPEND (-998)
#define W_BIT 2
struct vnode {int v_lock,v_mode,v_fs_e;unsigned v_inode_nr;off_t v_size;};
struct filp {int filp_count;struct vnode *filp_vno;};
struct fproc {struct filp *fp_filp[32];fd_set fp_cloexec_set;};
static int deny,fs_status,upgrades,truncations,put_count;
static int tll_locked_by_me(int *lock){return *lock;}
static int req_ftrunc(int fs,unsigned ino,off_t start,off_t end){assert(fs==1&&ino==2&&start==0&&end==0);truncations++;return fs_status;}
static int forbidden(struct fproc *p,struct vnode *v,int bit){assert(p&&v&&bit==W_BIT);return deny;}
static void upgrade_vnode_lock(struct vnode *v){assert(v->v_lock);upgrades++;}
static void put_vnode(struct vnode *v){assert(v);put_count++;}
#include "truncate.h"
static int regular(struct fproc *fp,struct vnode *vp,int oflags){int r=OK;switch(vp->v_mode&S_IFMT){
#include "regular.h"
    default:assert(0);
}return r;}
static int rollback(struct fproc *fp,struct filp *filp,struct vnode *vp,int fd,int r){
#include "rollback.h"
}
int main(void){
    struct vnode v={1,S_IFREG,1,2,17};struct fproc p={0};struct filp f={1,&v};int fd=5;
    assert(regular(&p,&v,0)==OK&&truncations==0&&upgrades==0&&v.v_size==17);
    deny=EACCES;assert(regular(&p,&v,O_TRUNC)==EACCES&&truncations==0&&upgrades==0&&v.v_size==17);deny=0;
    fs_status=EIO;int r=regular(&p,&v,O_TRUNC);assert(r==EIO&&truncations==1&&upgrades==1&&v.v_size==17);
    p.fp_filp[fd]=&f;FD_SET(fd,&p.fp_cloexec_set);FD_SET(7,&p.fp_cloexec_set);
    assert(rollback(&p,&f,&v,fd,r)==EIO&&!p.fp_filp[fd]&&!f.filp_count&&!f.filp_vno&&put_count==1);
    assert(!FD_ISSET(fd,&p.fp_cloexec_set)&&FD_ISSET(7,&p.fp_cloexec_set));
    fs_status=OK;assert(regular(&p,&v,O_TRUNC)==OK&&truncations==2&&upgrades==2&&v.v_size==0);
    /* Even an already empty existing file requires the truncate request. */
    assert(regular(&p,&v,O_TRUNC)==OK&&truncations==3&&upgrades==3);
    f.filp_count=1;f.filp_vno=&v;p.fp_filp[fd]=&f;FD_SET(fd,&p.fp_cloexec_set);
    assert(rollback(&p,&f,&v,fd,OK)==fd&&p.fp_filp[fd]==&f&&FD_ISSET(fd,&p.fp_cloexec_set));
    assert(rollback(&p,&f,&v,fd,SUSPEND)==SUSPEND&&p.fp_filp[fd]==&f&&FD_ISSET(fd,&p.fp_cloexec_set)&&put_count==1);
    printf("PASS: actual VFS regular O_TRUNC status, empty-file update and failed-open fd cleanup\n");return 0;
}
C
case ${VFS_OPEN_SANITIZE:-0} in
 0) set --;; 1) set -- -fsanitize=undefined -fno-sanitize-recover=all;;
 2) set -- -fsanitize=address,undefined -fno-sanitize-recover=all;; *) exit 2;;
esac
"${CC:-cc}" -std=gnu99 -O1 -g -Wall -Wextra -Werror "$@" "$work/test.c" -o "$work/test"
"$work/test"
