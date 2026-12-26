#ifndef _MINIX_SERVICE_TIMER_HELPERS_H
#define _MINIX_SERVICE_TIMER_HELPERS_H 1

#include <sys/types.h>
#include <sys/null.h>

/* Existing system timer provider declarations, independent of IPC layout. */
clock_t getticks(void);
#define sys_setalarm(exp, abs) sys_setalarm2(exp, abs, NULL, NULL)
int sys_setalarm2(clock_t exp_time, int abs_time, clock_t *time_left,
	clock_t *uptime);

#endif
