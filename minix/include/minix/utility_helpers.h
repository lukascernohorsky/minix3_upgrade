#ifndef _MINIX_UTILITY_HELPERS_H
#define _MINIX_UTILITY_HELPERS_H 1

/* Common environment parsing declarations and integer arithmetic.
 * These interfaces do not depend on the machine IPC layout. The
 * environment provider and panic implementation remain system services.
 */
#include <stdint.h>
#include <sys/cdefs.h>

/* Environment parsing return values. */
#define EP_BUF_SIZE   128	/* local buffer for env value */
#define EP_UNSET	0	/* variable not set */
#define EP_OFF		1	/* var = off */
#define EP_ON		2	/* var = on (or field left blank) */
#define EP_SET		3	/* var = 1:2:3 (nonblank field) */
#define EP_EGETKENV	4	/* sys_getkenv() failed ... */

extern int env_argc;
extern char **env_argv;

void env_setargs(int argc, char *argv[]);
int env_get_param(const char *key, char *value, int max_size);
void __dead env_panic(const char *key);
int env_parse(const char *env, const char *fmt, int field,
	long *param, long min, long max);

uint32_t sqrt_approx(uint32_t);

#endif /* _MINIX_UTILITY_HELPERS_H */
