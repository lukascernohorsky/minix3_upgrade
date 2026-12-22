#ifndef _AMD64_INT_CONST_H_
#define _AMD64_INT_CONST_H_

#if defined(__INTMAX_C_SUFFIX__)
#include <sys/common_int_const.h>
#elif defined(__INTMAX_C)
#define INT8_C(c)   __INT8_C(c)
#define INT16_C(c)  __INT16_C(c)
#define INT32_C(c)  __INT32_C(c)
#define INT64_C(c)  __INT64_C(c)
#define UINT8_C(c)  __UINT8_C(c)
#define UINT16_C(c) __UINT16_C(c)
#define UINT32_C(c) __UINT32_C(c)
#define UINT64_C(c) __UINT64_C(c)
#define INTMAX_C(c) __INTMAX_C(c)
#define UINTMAX_C(c) __UINTMAX_C(c)
#else
#error Native amd64 requires compiler integer constant definitions
#endif

#endif
