/* Ordinary VFS and MIB request shape checks for the native boot root.
 * These checks confer no permission: the dispatcher must also verify
 * the current server, live blocked caller, endpoint generation and
 * both mapped address ranges. */
#ifndef MINIX_AMD64_NATIVE_STARTUP_IO_H
#define MINIX_AMD64_NATIVE_STARTUP_IO_H

#include <sys/types.h>
#include <sys/sysctl.h>
#include <fcntl.h>
#include <minix/ipc.h>

static inline int
amd64_flock_command(int cmd)
{
    return cmd==F_GETLK || cmd==F_SETLK || cmd==F_SETLKW;
}

static inline int
amd64_flock_transfer(int cmd,int input,int read_done,vir_bytes address,
    size_t length,vir_bytes actual,size_t bytes)
{
    return amd64_flock_command(cmd) && address && actual==address &&
        length==sizeof(struct flock) && bytes==length &&
        (input || (cmd==F_GETLK && read_done));
}

/* NetBSD sysctlgetmibinfo uses a fixed version descriptor as input to
 * CTL_QUERY. MIB interprets it, including its version and private-node
 * checks. It is not a request to create, destroy or write a node. */
static inline int
amd64_init_mib_query(const mess_lc_mib_sysctl *req,size_t limit)
{
    return req && ((req->namelen==1 && req->name[0]==CTL_QUERY) ||
        (req->namelen==2 && req->name[0]>=0 && req->name[1]==CTL_QUERY)) &&
        req->newp && req->newlen==sizeof(struct sysctlnode) &&
        req->oldp && req->oldlen && req->oldlen<=limit;
}
#endif
