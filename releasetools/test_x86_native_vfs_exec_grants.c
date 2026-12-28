/* Host fixture of actual production req_readwrite and req_stat.
 * The mocked FS transport does not perform native kernel grant checks;
 * it verifies that the wrappers choose the correct grant and retry policy. */
#include "fs.h"
#include "vmnt.h"
#include <minix/com.h>
#include <minix/vfsif.h>
#include <sys/stat.h>
#include <string.h>
#define CHECK(e) do { if (!(e)) return __LINE__; } while (0)
static struct vmnt mountpoint;
static int direct,magic,revoke_count,handling,send_count,flags_seen,fail_once;
static endpoint_t owner_seen;
static vir_bytes addr_seen;
static size_t bytes_seen;
static int req_seen;
struct vmnt *find_vmnt(endpoint_t fs_e)
{
    if (fs_e!=MFS_PROC_NR) __builtin_trap();
    return &mountpoint;
}
cp_grant_id_t cpf_grant_direct(endpoint_t to, vir_bytes addr, size_t bytes, int flags)
{
    if (to!=MFS_PROC_NR) __builtin_trap();
    ++direct; owner_seen=VFS_PROC_NR; addr_seen=addr; bytes_seen=bytes; flags_seen=flags;
    return 17;
}
cp_grant_id_t cpf_grant_magic(endpoint_t to, endpoint_t owner, vir_bytes addr,
    size_t bytes, int flags)
{
    if (to!=MFS_PROC_NR) __builtin_trap();
    ++magic; owner_seen=owner; addr_seen=addr; bytes_seen=bytes; flags_seen=flags;
    return 17;
}
int cpf_revoke(cp_grant_id_t grant)
{
    if (grant!=17) __builtin_trap();
    ++revoke_count;
    if (fail_once) { fail_once=0; return GRANT_FAULTED; }
    return 0;
}
int vm_vfs_procctl_handlemem(endpoint_t ep, vir_bytes addr, vir_bytes len, int flags)
{
    if (ep!=INIT_PROC_NR || addr!=addr_seen || len!=bytes_seen || !flags)
        __builtin_trap();
    ++handling;
    return OK;
}
int fs_sendrec(endpoint_t fs_e, message *m)
{
    if (fs_e!=MFS_PROC_NR) __builtin_trap();
    ++send_count;
    req_seen=m->m_type;
    if (req_seen==REQ_STAT) {
        if (m->m_vfs_fs_stat.grant!=17 || m->m_vfs_fs_stat.inode!=10)
            __builtin_trap();
    } else {
        if ((req_seen!=REQ_READ && req_seen!=REQ_WRITE) ||
            m->m_vfs_fs_readwrite.grant!=17 || m->m_vfs_fs_readwrite.inode!=10)
            __builtin_trap();
        off_t pos=m->m_vfs_fs_readwrite.seek_pos;
        size_t bytes=m->m_vfs_fs_readwrite.nbytes;
        m->m_fs_vfs_readwrite.seek_pos=pos+(off_t)bytes;
        m->m_fs_vfs_readwrite.nbytes=bytes;
    }
    return OK;
}
void panic(const char *msg, ...) { (void)msg; __builtin_trap(); }
int main(void)
{
    mountpoint.m_fs_flags=RES_64BIT;
    const vir_bytes buffer=0x456000;
    size_t bytes=0;
    off_t pos=0;
    CHECK(req_stat(MFS_PROC_NR,10,VFS_PROC_NR,buffer)==OK);
    CHECK(direct==1 && magic==0 && revoke_count==1 && handling==0 &&
        flags_seen==CPF_WRITE && owner_seen==VFS_PROC_NR &&
        addr_seen==buffer && bytes_seen==sizeof(struct stat) && req_seen==REQ_STAT);
    CHECK(req_readwrite(MFS_PROC_NR,10,1024,READING,VFS_PROC_NR,buffer,4096,&pos,&bytes)==OK);
    CHECK(direct==2 && magic==0 && revoke_count==2 && handling==0 &&
        flags_seen==CPF_WRITE && bytes_seen==4096 && pos==5120 && bytes==4096 && req_seen==REQ_READ);
    CHECK(req_readwrite(MFS_PROC_NR,10,1024,WRITING,VFS_PROC_NR,buffer,4096,&pos,&bytes)==OK);
    CHECK(direct==3 && flags_seen==CPF_READ && req_seen==REQ_WRITE);
    CHECK(req_stat(MFS_PROC_NR,10,INIT_PROC_NR,buffer)==OK);
    CHECK(direct==3 && magic==1 && owner_seen==INIT_PROC_NR && flags_seen==(CPF_WRITE|CPF_TRY));
    fail_once=1;
    CHECK(req_readwrite(MFS_PROC_NR,10,1024,READING,INIT_PROC_NR,buffer,4096,&pos,&bytes)==OK);
    CHECK(direct==3 && magic==3 && owner_seen==INIT_PROC_NR &&
        flags_seen==CPF_WRITE && handling==1 && send_count==6 && revoke_count==6);
    mountpoint.m_fs_flags=0;
    CHECK(req_readwrite(MFS_PROC_NR,10,(off_t)INT_MAX+1,READING,VFS_PROC_NR,buffer,1,&pos,&bytes)==EINVAL);
    CHECK(direct==3 && magic==3 && revoke_count==6);
    return 0;
}
