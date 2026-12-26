#ifndef _MINIX_DIAGNOSTIC_HELPERS_H
#define _MINIX_DIAGNOSTIC_HELPERS_H 1

/* Ordinary diagnostic declarations shared by libsys and the kernel.
 * Do not require the target's IPC envelope merely to compile a caller.
 */
#include <sys/cdefs.h>

__dead void panic(const char *fmt, ...)
     __attribute__((__format__(__printf__,1,2)));
void util_stacktrace(void);

#endif /* _MINIX_DIAGNOSTIC_HELPERS_H */
