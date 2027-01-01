#!/bin/sh
# Actual delivery and copy predicates with inert process and address records.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/test.c" <<'C'
#include <stdint.h>
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>
#define NR_PROCS 8
#define VFS_PROC_NR 1
#define SYS_PROC 1
#define RTS_RECEIVING 2
#define SELF (-1)
#define VFS_RENAME 10
#define VFS_UTIMENS 11
#define VFS_CHMOD 12
#define PATH_MAX 1024
#define AMD64_BOOTSTRAP_PAGE_SIZE 4096
#define OK 0
typedef uintptr_t vir_bytes;
typedef int endpoint_t;
struct proc {int p_nr,p_endpoint,p_getfrom_e,s_flags,state;};
static struct proc procs[NR_PROCS], *current;
#define priv(p) (p)
#define proc_addr(i) (&procs[i])
#define get_cpulocal_var(x) current
#define RTS_ISSET(p,f) ((p)->state&(f))
static struct proc *endpoint_lookup(int ep) {return ep==procs[4].p_endpoint?&procs[4]:NULL;}
static int amd64_boot_copy_ready(struct proc *p) {return p==&procs[4];}
static int boot_rs_file_io(struct proc *p,int op) {(void)p;(void)op;return 0;}
static int check_range(struct proc *p,vir_bytes a,size_t n,int wr)
{assert(n&&p==&procs[wr?1:4]);return a==0xdead?EFAULT:OK;}
static int minix_ipc_path_is_inline(size_t len) {return len<=40;}
static struct {vir_bytes user_end;} kinfo={0x200000000ULL};
static struct {int endpoint,op;vir_bytes path,second_path;size_t path_len,second_len;} boot_user_io[NR_PROCS];
typedef struct {
    int m_type,m_source;
    struct {vir_bytes name1,name2;size_t len1,len2;} m_lc_vfs_link;
    struct {char *name;size_t len;} m_vfs_utimens;
    struct {vir_bytes name;size_t len;} m_lc_vfs_path;
} message;
C
awk '/^boot_vfs_metadata_paths\(/ {p=1;print "static void"} /^vfs_path_allowed\(/ {p=1;print "static int"}
p{print} p&&/^}/{p=0;n++} END{if(n!=2)exit 1}' minix/kernel/arch/x86_64/boot_copy.c >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
#define CHECK(addr,len) vfs_path_allowed(&procs[1],104,addr,SELF,0x8000,len)
#define RECORD() do { memset(boot_user_io,0,sizeof(boot_user_io));boot_vfs_metadata_paths(u,&m); } while(0)
int main(void)
{
    struct proc *u=&procs[4];
    current=&procs[1];current->p_endpoint=1;
    *u=(struct proc){4,104,1,0,RTS_RECEIVING};
    const vir_bytes a=0x100000040ULL,b=0x100010100ULL;
    message m={.m_source=104,.m_type=VFS_RENAME,.m_lc_vfs_link={a,b,7,8}};
    RECORD();
    assert(CHECK(a,7)==OK&&CHECK(b,8)==OK);
    assert(CHECK(a,8)==EPERM&&CHECK(b,7)==EPERM&&CHECK(a+1,7)==EPERM);
    assert(CHECK((uint32_t)a,7)==EPERM&&CHECK(b,0)==EPERM);
    assert(vfs_path_allowed(current,104,b,3,0x8000,8)==EPERM);
    assert(vfs_path_allowed(current,104,b,SELF,0xdead,8)==EFAULT);
    u->p_endpoint=204;assert(vfs_path_allowed(current,204,b,SELF,0x8000,8)==EPERM);
    u->p_endpoint=104;
    u->state=0;assert(CHECK(a,7)==EPERM);u->state=RTS_RECEIVING;
    u->s_flags=SYS_PROC;RECORD();assert(CHECK(a,7)==EPERM);u->s_flags=0;
    u->p_getfrom_e=3;RECORD();assert(!boot_user_io[4].path);u->p_getfrom_e=1;
    m.m_lc_vfs_link.name2=kinfo.user_end-7;RECORD();assert(CHECK(a,7)==EPERM);
    m.m_lc_vfs_link.name2=b;m.m_lc_vfs_link.len1=PATH_MAX+1;RECORD();assert(CHECK(b,8)==EPERM);
    m.m_type=VFS_UTIMENS;m.m_vfs_utimens.name=(char *)a;m.m_vfs_utimens.len=7;
    RECORD();assert(CHECK(a,7)==OK&&CHECK(b,8)==EPERM);
    m.m_type=VFS_CHMOD;m.m_lc_vfs_path.name=b;m.m_lc_vfs_path.len=40;
    RECORD();assert(CHECK(b,40)==EPERM);
    m.m_lc_vfs_path.len=41;RECORD();assert(CHECK(b,41)==OK&&CHECK(a,7)==EPERM);
    m.m_type=99;RECORD();assert(CHECK(b,41)==EPERM);
    puts("PASS: native VFS rename pair, timestamp and long chmod inputs bound to the exact blocked caller and message");
}
C
"${CC:-cc}" -std=c17 -Wall -Wextra -Werror "$tmp/test.c" -o "$tmp/test"
"$tmp/test"
