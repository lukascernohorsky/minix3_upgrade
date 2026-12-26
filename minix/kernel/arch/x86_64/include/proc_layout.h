#ifndef _MINIX_AMD64_PROC_LAYOUT_H
#define _MINIX_AMD64_PROC_LAYOUT_H

#if !defined(__x86_64__) || !defined(__LP64__)
#error AMD64 process layout requires a native LP64 target
#endif

/* Actual common struct proc and native machine types, independent of
 * the as-yet-unwired native interrupt and loader implementation. */
#include <minix/config.h>
#include <minix/ipc.h>
#include <minix/timers.h>
#include <machine/archtypes.h>
#include "kernel/proc.h"

#endif /* _MINIX_AMD64_PROC_LAYOUT_H */
