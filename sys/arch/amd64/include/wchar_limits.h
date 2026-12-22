#ifndef _AMD64_WCHAR_LIMITS_H_
#define _AMD64_WCHAR_LIMITS_H_

#define WCHAR_MAX __WCHAR_MAX__
#if WCHAR_MAX > 0x7fffffff
#define WCHAR_MIN 0
#else
#define WCHAR_MIN (-WCHAR_MAX - 1)
#endif
#define WINT_MAX __WINT_MAX__
#if WINT_MAX > 0x7fffffff
#define WINT_MIN 0
#else
#define WINT_MIN (-WINT_MAX - 1)
#endif

#endif
