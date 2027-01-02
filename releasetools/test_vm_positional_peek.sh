#!/bin/sh
# Actual VFS positional peek and filesystem wire request implementations.
# The file description is shared by two descriptors in this host fixture.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#define OK 0
#define R_BIT 1
#define NO_DEV 0
#define VNODE_READ 1
#define RES_64BIT 1
#define REQ_PEEK 11
#define REQ_BPEEK 12
typedef uint64_t u64_t;
typedef uint32_t u32_t;
typedef int endpoint_t;
struct fproc {int x;};
struct vnode {mode_t v_mode; dev_t v_sdev; endpoint_t v_bfs_e,v_fs_e; ino_t v_inode_nr;};
struct filp {int filp_count,filp_mode; off_t filp_pos; struct vnode *filp_vno;};
struct vmnt {int m_fs_flags;};
typedef struct {int m_type; union {
    struct {ino_t inode; off_t seek_pos; int grant; size_t nbytes;} m_vfs_fs_readwrite;
    struct {dev_t device; off_t seek_pos; size_t nbytes;} m_vfs_fs_breadwrite;
    struct {size_t nbytes;} m_fs_vfs_readwrite, m_fs_vfs_breadwrite;
};} message;
static struct fproc vm,user;
static struct vnode vnode={.v_mode=S_IFREG,.v_sdev=9,.v_bfs_e=18,.v_fs_e=19,.v_inode_nr=27};
static struct filp filp={.filp_count=2,.filp_mode=R_BIT,.filp_vno=&vnode,.filp_pos=123};
static struct vmnt mount={RES_64BIT};
static int locked, blocklocked, calls, error, found=1, err_code=EBADF, response;
static off_t wanted;
static struct filp *get_filp2(struct fproc *p,int fd,int type) {
    assert(p==&vm || p==&user); assert(type==VNODE_READ && !locked);
    if(fd!=4)return NULL;
    locked=1;return &filp;
}
static void unlock_filp(struct filp *f) {assert(f==&filp && locked && !blocklocked);locked=0;}
static void lock_bsf(void) {assert(locked && !blocklocked);blocklocked=1;}
static void unlock_bsf(void) {assert(locked && blocklocked);blocklocked=0;}
static struct vmnt *find_vmnt(endpoint_t ep) {assert(ep==19);return found?&mount:NULL;}
static int fs_sendrec(endpoint_t ep,message *m) {
    assert(locked && filp.filp_pos==123);
    if(m->m_type==REQ_PEEK) {
        assert(ep==19 && !blocklocked && m->m_vfs_fs_readwrite.inode==27 &&
            m->m_vfs_fs_readwrite.grant==-1 && m->m_vfs_fs_readwrite.seek_pos==wanted &&
            m->m_vfs_fs_readwrite.nbytes==4096);
        m->m_fs_vfs_readwrite.nbytes=response;
    } else {
        assert(m->m_type==REQ_BPEEK && ep==18 && blocklocked &&
            m->m_vfs_fs_breadwrite.device==9 && m->m_vfs_fs_breadwrite.seek_pos==wanted &&
            m->m_vfs_fs_breadwrite.nbytes==4096);
        m->m_fs_vfs_breadwrite.nbytes=response;
    }
    calls++;return error;
}
C
sed -n '/^int req_bpeek(/,/^}/p; /^int req_peek(/,/^}/p' minix/servers/vfs/request.c >> "$work/test.c"
sed -n '/^int actual_peek_at(/,/^}/p' minix/servers/vfs/read.c >> "$work/test.c"
cat >> "$work/test.c" <<'C'
static void clean(void) {assert(!locked && !blocklocked && filp.filp_pos==123);}
int main(void) {
    for(unsigned i=0;i<32;i++) {
        vnode.v_mode=S_IFREG; mount.m_fs_flags=RES_64BIT; found=1;
        wanted=(off_t)i*4096; calls=0; error=0; response=4096;
        assert(actual_peek_at(&vm,4,wanted,4096)==OK);clean();
        response=17;assert(actual_peek_at(&vm,4,wanted,4096)==OK);clean();
        response=0;assert(actual_peek_at(&vm,4,wanted,4096)==EFAULT);clean();
        response=4097;assert(actual_peek_at(&vm,4,wanted,4096)==EIO);clean();
        error=EIO;assert(actual_peek_at(&vm,4,wanted,4096)==EIO);clean();
        error=0;response=4096;assert(calls==5);
        assert(actual_peek_at(&vm,4,UINT64_MAX,4096)==EINVAL);clean();
        assert(actual_peek_at(&vm,4,INT64_MAX,4096)==EINVAL);clean();
        assert(actual_peek_at(&vm,4,0,0)==EINVAL);clean();
        assert(actual_peek_at(&vm,4,0,UINT32_MAX)==EINVAL);clean();
        assert(actual_peek_at(&vm,5,0,4096)==EBADF);clean();
        filp.filp_mode=0;assert(actual_peek_at(&vm,4,0,4096)==EBADF);clean();
        filp.filp_mode=R_BIT;vnode.v_mode=S_IFIFO;
        assert(actual_peek_at(&vm,4,0,4096)==EINVAL);clean();
        assert(calls==5);
        vnode.v_mode=S_IFREG;wanted=UINT64_C(1)<<34;mount.m_fs_flags=0;
        assert(actual_peek_at(&vm,4,wanted,4096)==EINVAL);clean();
        found=0;assert(actual_peek_at(&vm,4,wanted,4096)==EINVAL);clean();
        mount.m_fs_flags=RES_64BIT;found=1;
        assert(actual_peek_at(&vm,4,wanted,4096)==OK);clean();
        vnode.v_mode=S_IFBLK;assert(actual_peek_at(&vm,4,wanted,4096)==OK);clean();
        response=0;assert(actual_peek_at(&vm,4,wanted,4096)==EFAULT);clean();
        error=EIO;assert(actual_peek_at(&vm,4,wanted,4096)==EIO);clean();
        vnode.v_sdev=NO_DEV;assert(actual_peek_at(&vm,4,wanted,4096)==EINVAL);clean();
        vnode.v_sdev=9;
        assert(calls==9);
    }
    puts("PASS: actual positional VFS FDIO, regular and block EOF, range, access and I/O checks (32 lifecycles)");
}
C
for flags in '' '-fsanitize=undefined -fno-sanitize-recover=all'; do
    ${CC:-cc} -std=gnu99 -Wall -Wextra -Werror $flags "$work/test.c" -o "$work/test"
    "$work/test"
done
