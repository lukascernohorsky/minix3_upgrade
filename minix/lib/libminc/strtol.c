/* Adapted from common/lib/libc/stdlib/strtoul.c */
#include <sys/cdefs.h>

#ifdef _STANDALONE
#include <sys/param.h>
#include <lib/libkern/libkern.h>
#include <lib/libsa/stand.h>
#else
#include <assert.h>
#include <ctype.h>
#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <stdlib.h>
#endif

#define	_FUNCNAME	strtol
#define	__INT		long
#define	__INT_MIN	LONG_MIN
#define	__INT_MAX	LONG_MAX

long    strtol(const char * __restrict, char ** __restrict, int);

#include "_strtol.h"
