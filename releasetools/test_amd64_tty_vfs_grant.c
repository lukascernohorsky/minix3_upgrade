/* Observe actual VFS make_ioctl_grant on ordinary TTY requests.
 * The grant provider is an inert local recorder; no real grant is made. */
#include "fs.h"
#include "native_tty_ioctl.h"
#include <sys/ioctl.h>
#include <stdio.h>
#include <stdlib.h>

static unsigned calls;
static size_t observed_length;
static int observed_access;
static endpoint_t observed_driver,observed_user;
static vir_bytes observed_buf;

cp_grant_id_t
cpf_grant_magic(endpoint_t driver,endpoint_t user,vir_bytes buf,size_t size,int access)
{
    calls++;
    observed_driver=driver; observed_user=user; observed_buf=buf;
    observed_length=size; observed_access=access;
    return 17;
}
void panic(const char *fmt,...) { (void)fmt; abort(); }

int main(void)
{
    const unsigned long requests[]={TIOCGLINED,TIOCGETA,TIOCGWINSZ,TIOCGQSIZE,TIOCGETD,
        TIOCSETA,TIOCSETAW,TIOCSETAF,TIOCSWINSZ,TIOCFLUSH};
    for (unsigned i=0;i<sizeof(requests)/sizeof(requests[0]);i++) {
        size_t bytes;
        int reads;
        if (!amd64_tty_ioctl_info(requests[i],&bytes,&reads)) return 1;
        if (make_ioctl_grant(TTY_PROC_NR,0x800e,4096,requests[i])!=17 ||
            calls!=i+1 || observed_driver!=TTY_PROC_NR || observed_user!=0x800e ||
            observed_buf!=4096 || observed_length!=bytes ||
            observed_access!=(reads?CPF_READ:CPF_WRITE))
            return 2;
    }
    puts("PASS: actual VFS make_ioctl_grant direction and byte counts for ordinary TTY controls");
    return 0;
}
