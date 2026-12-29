/* SPDX-License-Identifier: BSD-2-Clause
 * Ordinary TTY data operations with the exact request ABI. These sizes
 * and directions constrain the actual VFS grant; they grant no access.
 * Hardware-specific control, arbitrary ioctl codes and unrelated devices
 * are deliberately outside this startup scope.
 */
#ifndef NATIVE_TTY_IOCTL_H
#define NATIVE_TTY_IOCTL_H
#include <stddef.h>
#include <stdint.h>
#include <sys/termios.h>
#include <sys/ttycom.h>
static inline int
amd64_tty_ioctl_info(unsigned long request,size_t *size,int *driver_reads)
{
    size_t n;
    int input=0;
    switch(request) {
    case TIOCGLINED: n=sizeof(linedn_t); break;
    case TIOCGETA: n=sizeof(struct termios); break;
    case TIOCGWINSZ: n=sizeof(struct winsize); break;
    case TIOCGQSIZE: case TIOCGETD: n=sizeof(int); break;
    case TIOCSETA: case TIOCSETAW: case TIOCSETAF:
        n=sizeof(struct termios); input=1; break;
    case TIOCSWINSZ: n=sizeof(struct winsize); input=1; break;
    case TIOCFLUSH: n=sizeof(int); input=1; break;
    default: return 0;
    }
    *size=n; *driver_reads=input;
    return 1;
}
static inline int
amd64_tty_ioctl_grant_matches(unsigned long request,int driver_reads,
    uintptr_t base,size_t length,uintptr_t grant_start,size_t grant_len,
    uintptr_t offset,size_t bytes)
{
    size_t expected;
    int input;
    return amd64_tty_ioctl_info(request,&expected,&input) &&
        base && expected==length && input==driver_reads &&
        grant_start==base && grant_len==length && !offset && bytes==length;
}
#endif
