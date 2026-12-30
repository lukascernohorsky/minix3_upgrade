/* Native AMD64 bounded condition polling using the kernel's coarse uptime.
 * The i386 TSC calibration path is not a qualified AMD64 timer source. */
#include <minix/syslib.h>
#include <minix/sysutil.h>
#include <minix/spin.h>
#include "delay_ticks.h"

enum { SPIN_FIRST, SPIN_START, SPIN_UPTIME, SPIN_FINISHED };

void
spin_init(spin_t *s, u32_t usecs)
{
    s->s_state = SPIN_FIRST;
    s->s_usecs = usecs;
    s->s_base_tsc = 0;
    s->s_base_uptime = 0;
    s->s_timeout = FALSE;
}

static int
spin_expired(spin_t *s)
{
    s->s_state = SPIN_FINISHED;
    s->s_timeout = TRUE;
    return FALSE;
}

int
spin_check(spin_t *s)
{
    u32_t hz;
    clock_t ticks, elapsed;

    switch (s->s_state) {
    case SPIN_FIRST:
        s->s_state = SPIN_START;
        return TRUE; /* even zero timeouts check the condition once */
    case SPIN_START:
        if (!s->s_usecs)
            return spin_expired(s);
        if (sys_getinfo(GET_HZ, &hz, sizeof(hz), 0, 0) != OK ||
            native_delay_ticks(s->s_usecs, hz, &ticks) != OK)
            return spin_expired(s);
        /* Reuse the opaque historical TSC storage for the bounded tick
         * budget; the public spin_t layout remains identical. */
        s->s_base_tsc = ticks;
        s->s_base_uptime = getticks();
        s->s_state = SPIN_UPTIME;
        return TRUE;
    case SPIN_UPTIME:
        elapsed = (clock_t)(getticks() - s->s_base_uptime);
        if (elapsed > TMRDIFF_MAX || elapsed >= s->s_base_tsc)
            return spin_expired(s);
        return TRUE;
    case SPIN_FINISHED:
        return FALSE;
    default:
        panic("spin_check: invalid state %d", s->s_state);
    }
}
