/* Actual target IPC definitions; no kernel access or device operations. */
#include "native_startup_io.h"
#include <stdio.h>
#include <string.h>
#include <utmpx.h>
_Static_assert(sizeof(struct utmpx)==520,"BIOS session-record qualification size");

#define CHECK(x) do { if (!(x)) { printf("startup IO:%d\n",__LINE__); return 1; } } while (0)
int main(void)
{
    const int commands[]={ F_GETLK,F_SETLK,F_SETLKW,F_FREESP,F_GETFD,0 };
    size_t bytes=sizeof(struct flock);
    for (size_t i=0;i<sizeof(commands)/sizeof(commands[0]);i++) {
        int cmd=commands[i];
        CHECK(amd64_flock_command(cmd)==(i<3));
        CHECK(amd64_flock_transfer(cmd,1,0,4096,bytes,4096,bytes)==(i<3));
        CHECK(!amd64_flock_transfer(cmd,0,0,4096,bytes,4096,bytes));
        CHECK(amd64_flock_transfer(cmd,0,1,4096,bytes,4096,bytes)==(i==0));
        CHECK(!amd64_flock_transfer(cmd,1,0,4096,bytes,4097,bytes));
        CHECK(!amd64_flock_transfer(cmd,1,0,4096,bytes,4096,bytes-1));
        CHECK(!amd64_flock_transfer(cmd,1,0,4096,bytes+1,4096,bytes+1));
        CHECK(!amd64_flock_transfer(cmd,1,0,0,bytes,0,bytes));
    }
    message m;
    memset(&m,0,sizeof(m));
    mess_lc_mib_sysctl *q=&m.m_lc_mib_sysctl;
    q->newp=4096; q->newlen=sizeof(struct sysctlnode);
    q->oldp=8192; q->oldlen=1024;
    q->namelen=1; q->name[0]=CTL_QUERY;
    CHECK(amd64_init_mib_query(q,4096));
    q->namelen=2; q->name[0]=1234; q->name[1]=CTL_QUERY;
    CHECK(amd64_init_mib_query(q,4096));
    for (size_t i=0;i<4;i++) {
        const int rejected[]={CTL_CREATE,CTL_DESTROY,CTL_DESCRIBE,0};
        q->name[1]=rejected[i]; CHECK(!amd64_init_mib_query(q,4096));
    }
    q->name[1]=CTL_QUERY; q->name[0]=-1; CHECK(!amd64_init_mib_query(q,4096));
    q->name[0]=1234; q->namelen=3; CHECK(!amd64_init_mib_query(q,4096));
    q->namelen=2; q->oldlen=4097; CHECK(!amd64_init_mib_query(q,4096));
    q->oldlen=4096; q->oldp=0; CHECK(!amd64_init_mib_query(q,4096));
    q->oldp=8192; q->newlen--; CHECK(!amd64_init_mib_query(q,4096));
    q->newlen++; q->newp=0; CHECK(!amd64_init_mib_query(q,4096));
    CHECK(!amd64_init_mib_query(NULL,4096));
    puts("PASS: native file-lock and INIT read-only MIB query exact request shapes");
    return 0;
}
