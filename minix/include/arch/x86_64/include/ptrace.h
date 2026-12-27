/* Native MINIX AMD64 generic ptrace compatibility header. */
#ifndef _MINIX_AMD64_PTRACE_H_
#define _MINIX_AMD64_PTRACE_H_

/* The MI MINIX T_* requests in <sys/ptrace.h> remain available for the
 * common process-manager sources. Native machine-specific register and
 * tracing requests are not qualified; do not advertise i386 commands
 * or __HAVE_PTRACE_MACHDEP on this architecture. */
#define PT_MACHDEP_STRINGS

#endif
