/* Public-header ABI and ordinary local timing. No system time modification. */
#if defined(__minix)
#define _NETBSD_SOURCE 1
#else
#define _XOPEN_SOURCE 700
#endif
#include <sys/time.h>
#include <time.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>

static int failed(int code, const char *stage)
{
    fprintf(stderr, "PERL_HEADER_RESOLVED_TIME_FAILED %s errno=%d\n", stage, errno);
    return code;
}

int main(int argc, char **argv)
{
    struct timeval before, after;
    struct timespec start, end, resolution, sleep = {0, 50000000L}, remaining;
    struct itimerval timer = {{0, 0}, {60, 0}}, off = {{0, 0}, {0, 0}}, current;
    if (argc == 2 && !strcmp(argv[1], "errno")) {
        printf("%d %d %d %d %d %d\n", ENOENT, EINVAL, EAGAIN, EBADF, EEXIST, EINTR);
        return 0;
    }
    if (argc != 1) return 2;
    if (gettimeofday(&before, NULL) || before.tv_sec <= 0 || before.tv_usec < 0 || before.tv_usec >= 1000000) return failed(3,"gettimeofday");
    if (clock_gettime(CLOCK_REALTIME, &start) || clock_getres(CLOCK_REALTIME, &resolution) ||
        start.tv_sec <= 0 || start.tv_nsec < 0 || start.tv_nsec >= 1000000000L ||
        resolution.tv_sec < 0 || resolution.tv_nsec < 0 || resolution.tv_nsec >= 1000000000L ||
        (resolution.tv_sec == 0 && resolution.tv_nsec == 0)) return failed(4,"clock_gettime/getres");
    while (nanosleep(&sleep, &remaining)) {
        if (errno != EINTR) return failed(5,"nanosleep");
        sleep = remaining;
    }
    if (gettimeofday(&after, NULL) || clock_gettime(CLOCK_REALTIME, &end) ||
        after.tv_usec < 0 || after.tv_usec >= 1000000 || end.tv_nsec < 0 || end.tv_nsec >= 1000000000L ||
        after.tv_sec < before.tv_sec || (after.tv_sec == before.tv_sec && after.tv_usec <= before.tv_usec) ||
        end.tv_sec < start.tv_sec || (end.tv_sec == start.tv_sec && end.tv_nsec <= start.tv_nsec)) return failed(6,"wall clock advance");
    /* Standalone process owns its timer. Arm far in the future, read and
     * disarm immediately: no delivered signal or external action needed. */
    if (getitimer(ITIMER_REAL, &current) || current.it_value.tv_sec || current.it_value.tv_usec) return failed(7,"initial getitimer");
    if (setitimer(ITIMER_REAL, &timer, NULL)) return failed(8,"setitimer arm");
    if (getitimer(ITIMER_REAL, &current)) { (void)setitimer(ITIMER_REAL, &off, NULL); return failed(9,"getitimer armed"); }
    if (setitimer(ITIMER_REAL, &off, NULL)) return failed(10,"setitimer disarm");
    if (current.it_value.tv_sec < 0 || current.it_value.tv_sec > 60 ||
        current.it_value.tv_usec < 0 || current.it_value.tv_usec >= 1000000 ||
        (!current.it_value.tv_sec && !current.it_value.tv_usec)) return failed(11,"timer range");
    if (getitimer(ITIMER_REAL, &current) || current.it_value.tv_sec || current.it_value.tv_usec) return failed(12,"getitimer disarmed");
    puts("PERL_HEADER_RESOLVED_TIME_OK gettimeofday/clock_gettime/getres/nanosleep/getitimer/setitimer");
    return 0;
}
