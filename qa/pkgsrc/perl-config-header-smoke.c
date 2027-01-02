/* Compile the actual generated Configure header with the native compiler.
 * Do not substitute any missing type macros or infer them from the host. */
#include <sys/types.h>
#include <stddef.h>
#include <limits.h>
#include <time.h>
#include <stdlib.h>
#include <dirent.h>
#include <sys/time.h>
#include <config.h>
#ifndef _config_h_
#error generated config.h guard missing
#endif
#if !defined(I8TYPE) || !defined(U32TYPE) || !defined(IVTYPE) || !defined(NVTYPE) || !defined(Size_t) || !defined(USE_PERLIO)
#error incomplete Perl Configure header
#endif
#if !defined(HAS_SETENV) || !defined(HAS_UNSETENV) || !defined(HAS_TIME)
#error header-resolved libc API missing from generated Perl header
#endif
#if !defined(I_DIRENT) || !defined(Direntry_t) || !defined(HAS_READDIR) || !defined(HAS_SEEKDIR) || !defined(HAS_TELLDIR) || !defined(HAS_REWINDDIR) || !defined(HAS_DIRFD) || !defined(HAS_FDOPENDIR) || defined(VOID_CLOSEDIR)
#error measured directory API missing or incorrect in generated Perl header
#endif
#if !defined(HAS_GETTIMEOFDAY) || !defined(HAS_NANOSLEEP) || !defined(HAS_GETITIMER) || !defined(HAS_SETITIMER)
#error measured time API missing from generated Perl header
#endif
#define CHECK(name, expression) typedef char name[(expression) ? 1 : -1]
CHECK(i8_size, sizeof(I8TYPE) == I8SIZE && sizeof(I8TYPE) * CHAR_BIT == 8);
CHECK(u32_size, sizeof(U32TYPE) == U32SIZE && sizeof(U32TYPE) * CHAR_BIT == 32);
CHECK(iv_size, sizeof(IVTYPE) == IVSIZE);
CHECK(nv_size, sizeof(NVTYPE) == NVSIZE);
CHECK(size_t_size, sizeof(Size_t) == Size_t_size && sizeof(Size_t) == sizeof(size_t));
CHECK(ptr_size, sizeof(void *) == PTRSIZE);
CHECK(time_size, sizeof(Time_t) == sizeof(time_t));
int main(void) { struct timeval tv; if (gettimeofday(&tv, NULL)) return 5; DIR *d = opendir("."); Direntry_t *de; if (!d) return 3; de = readdir(d); if (!de || closedir(d)) return 4; Time_t now; if (time(&now) == (time_t)-1) return 2; I8TYPE i = -1; U32TYPE u = 1; IVTYPE v = -1; NVTYPE n = 1.5; Size_t s = sizeof(void *); return !(i < 0 && u == 1 && v < 0 && n > 1 && s == PTRSIZE); }
