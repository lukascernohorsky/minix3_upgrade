/* Host model using the actual target terminal request definitions.
 * No ioctl, device access or real grants are issued by this fixture. */
#include "native_tty_ioctl.h"
#include <minix/ioctl.h>
#include <stdio.h>
int main(void)
{
    const unsigned long read_requests[]={TIOCGLINED,TIOCGETA,TIOCGWINSZ,TIOCGQSIZE,TIOCGETD};
    const unsigned long write_requests[]={TIOCSETA,TIOCSETAW,TIOCSETAF,TIOCSWINSZ,TIOCFLUSH};
    for (unsigned dir=0;dir<2;dir++) {
        const unsigned long *requests=dir?write_requests:read_requests;
        for (unsigned i=0;i<5;i++) {
            size_t bytes;
            int input;
            unsigned long req=requests[i];
            if (!amd64_tty_ioctl_info(req,&bytes,&input) ||
                input!=(int)dir || bytes!=_MINIX_IOCTL_SIZE(req) ||
                !!_MINIX_IOCTL_IOW(req)!=input || !!_MINIX_IOCTL_IOR(req)==input)
                return 1;
            if (!amd64_tty_ioctl_grant_matches(req,input,4096,bytes,4096,bytes,0,bytes) ||
                amd64_tty_ioctl_grant_matches(req,!input,4096,bytes,4096,bytes,0,bytes) ||
                amd64_tty_ioctl_grant_matches(req,input,4096,bytes,4097,bytes,0,bytes) ||
                amd64_tty_ioctl_grant_matches(req,input,4096,bytes,4096,bytes+1,0,bytes) ||
                amd64_tty_ioctl_grant_matches(req,input,4096,bytes,4096,bytes,1,bytes) ||
                amd64_tty_ioctl_grant_matches(req,input,4096,bytes,4096,bytes,0,bytes+1))
                return 2;
        }
    }
    size_t bytes; int input;
    if (amd64_tty_ioctl_info(TIOCSETD,&bytes,&input) ||
        amd64_tty_ioctl_info(TIOCSCTTY,&bytes,&input) ||
        amd64_tty_ioctl_info(0,&bytes,&input))
        return 3;
    puts("PASS: actual ordinary TTY ioctl ABI and exact VFS grant bounds");
    return 0;
}
