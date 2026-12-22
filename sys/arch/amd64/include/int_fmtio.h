#ifndef _AMD64_INT_FMTIO_H_
#define _AMD64_INT_FMTIO_H_

#ifdef __INTPTR_FMTd__
#include <sys/common_int_fmtio.h>
#else

/* LP64 GCC fallback. The fast types follow the compiler, not a
 * fixed assumption about int_fast16_t or int_fast32_t. */
#if __INT_FAST8_MAX__ == 0x7f
#define __AMD64_FAST8_FMT "hh"
#elif __INT_FAST8_MAX__ == 0x7fff
#define __AMD64_FAST8_FMT "h"
#elif __INT_FAST8_MAX__ == 0x7fffffff
#define __AMD64_FAST8_FMT ""
#elif __INT_FAST8_MAX__ == 0x7fffffffffffffffL
#define __AMD64_FAST8_FMT "l"
#else
#error Unsupported amd64 fast integer width
#endif
#if __INT_FAST16_MAX__ == 0x7f
#define __AMD64_FAST16_FMT "hh"
#elif __INT_FAST16_MAX__ == 0x7fff
#define __AMD64_FAST16_FMT "h"
#elif __INT_FAST16_MAX__ == 0x7fffffff
#define __AMD64_FAST16_FMT ""
#elif __INT_FAST16_MAX__ == 0x7fffffffffffffffL
#define __AMD64_FAST16_FMT "l"
#else
#error Unsupported amd64 fast integer width
#endif
#if __INT_FAST32_MAX__ == 0x7f
#define __AMD64_FAST32_FMT "hh"
#elif __INT_FAST32_MAX__ == 0x7fff
#define __AMD64_FAST32_FMT "h"
#elif __INT_FAST32_MAX__ == 0x7fffffff
#define __AMD64_FAST32_FMT ""
#elif __INT_FAST32_MAX__ == 0x7fffffffffffffffL
#define __AMD64_FAST32_FMT "l"
#else
#error Unsupported amd64 fast integer width
#endif
#if __INT_FAST64_MAX__ == 0x7f
#define __AMD64_FAST64_FMT "hh"
#elif __INT_FAST64_MAX__ == 0x7fff
#define __AMD64_FAST64_FMT "h"
#elif __INT_FAST64_MAX__ == 0x7fffffff
#define __AMD64_FAST64_FMT ""
#elif __INT_FAST64_MAX__ == 0x7fffffffffffffffL
#define __AMD64_FAST64_FMT "l"
#else
#error Unsupported amd64 fast integer width
#endif

#define PRId8 "hh" "d"
#define PRId16 "h" "d"
#define PRId32 "" "d"
#define PRId64 "l" "d"
#define PRIdLEAST8 "hh" "d"
#define PRIdLEAST16 "h" "d"
#define PRIdLEAST32 "" "d"
#define PRIdLEAST64 "l" "d"
#define PRIdFAST8 __AMD64_FAST8_FMT "d"
#define PRIdFAST16 __AMD64_FAST16_FMT "d"
#define PRIdFAST32 __AMD64_FAST32_FMT "d"
#define PRIdFAST64 __AMD64_FAST64_FMT "d"
#define PRIdMAX "l" "d"
#define PRIdPTR "l" "d"

#define PRIi8 "hh" "i"
#define PRIi16 "h" "i"
#define PRIi32 "" "i"
#define PRIi64 "l" "i"
#define PRIiLEAST8 "hh" "i"
#define PRIiLEAST16 "h" "i"
#define PRIiLEAST32 "" "i"
#define PRIiLEAST64 "l" "i"
#define PRIiFAST8 __AMD64_FAST8_FMT "i"
#define PRIiFAST16 __AMD64_FAST16_FMT "i"
#define PRIiFAST32 __AMD64_FAST32_FMT "i"
#define PRIiFAST64 __AMD64_FAST64_FMT "i"
#define PRIiMAX "l" "i"
#define PRIiPTR "l" "i"

#define PRIo8 "hh" "o"
#define PRIo16 "h" "o"
#define PRIo32 "" "o"
#define PRIo64 "l" "o"
#define PRIoLEAST8 "hh" "o"
#define PRIoLEAST16 "h" "o"
#define PRIoLEAST32 "" "o"
#define PRIoLEAST64 "l" "o"
#define PRIoFAST8 __AMD64_FAST8_FMT "o"
#define PRIoFAST16 __AMD64_FAST16_FMT "o"
#define PRIoFAST32 __AMD64_FAST32_FMT "o"
#define PRIoFAST64 __AMD64_FAST64_FMT "o"
#define PRIoMAX "l" "o"
#define PRIoPTR "l" "o"

#define PRIu8 "hh" "u"
#define PRIu16 "h" "u"
#define PRIu32 "" "u"
#define PRIu64 "l" "u"
#define PRIuLEAST8 "hh" "u"
#define PRIuLEAST16 "h" "u"
#define PRIuLEAST32 "" "u"
#define PRIuLEAST64 "l" "u"
#define PRIuFAST8 __AMD64_FAST8_FMT "u"
#define PRIuFAST16 __AMD64_FAST16_FMT "u"
#define PRIuFAST32 __AMD64_FAST32_FMT "u"
#define PRIuFAST64 __AMD64_FAST64_FMT "u"
#define PRIuMAX "l" "u"
#define PRIuPTR "l" "u"

#define PRIx8 "hh" "x"
#define PRIx16 "h" "x"
#define PRIx32 "" "x"
#define PRIx64 "l" "x"
#define PRIxLEAST8 "hh" "x"
#define PRIxLEAST16 "h" "x"
#define PRIxLEAST32 "" "x"
#define PRIxLEAST64 "l" "x"
#define PRIxFAST8 __AMD64_FAST8_FMT "x"
#define PRIxFAST16 __AMD64_FAST16_FMT "x"
#define PRIxFAST32 __AMD64_FAST32_FMT "x"
#define PRIxFAST64 __AMD64_FAST64_FMT "x"
#define PRIxMAX "l" "x"
#define PRIxPTR "l" "x"

#define PRIX8 "hh" "X"
#define PRIX16 "h" "X"
#define PRIX32 "" "X"
#define PRIX64 "l" "X"
#define PRIXLEAST8 "hh" "X"
#define PRIXLEAST16 "h" "X"
#define PRIXLEAST32 "" "X"
#define PRIXLEAST64 "l" "X"
#define PRIXFAST8 __AMD64_FAST8_FMT "X"
#define PRIXFAST16 __AMD64_FAST16_FMT "X"
#define PRIXFAST32 __AMD64_FAST32_FMT "X"
#define PRIXFAST64 __AMD64_FAST64_FMT "X"
#define PRIXMAX "l" "X"
#define PRIXPTR "l" "X"

#define SCNd8 "hh" "d"
#define SCNd16 "h" "d"
#define SCNd32 "" "d"
#define SCNd64 "l" "d"
#define SCNdLEAST8 "hh" "d"
#define SCNdLEAST16 "h" "d"
#define SCNdLEAST32 "" "d"
#define SCNdLEAST64 "l" "d"
#define SCNdFAST8 __AMD64_FAST8_FMT "d"
#define SCNdFAST16 __AMD64_FAST16_FMT "d"
#define SCNdFAST32 __AMD64_FAST32_FMT "d"
#define SCNdFAST64 __AMD64_FAST64_FMT "d"
#define SCNdMAX "l" "d"
#define SCNdPTR "l" "d"

#define SCNi8 "hh" "i"
#define SCNi16 "h" "i"
#define SCNi32 "" "i"
#define SCNi64 "l" "i"
#define SCNiLEAST8 "hh" "i"
#define SCNiLEAST16 "h" "i"
#define SCNiLEAST32 "" "i"
#define SCNiLEAST64 "l" "i"
#define SCNiFAST8 __AMD64_FAST8_FMT "i"
#define SCNiFAST16 __AMD64_FAST16_FMT "i"
#define SCNiFAST32 __AMD64_FAST32_FMT "i"
#define SCNiFAST64 __AMD64_FAST64_FMT "i"
#define SCNiMAX "l" "i"
#define SCNiPTR "l" "i"

#define SCNo8 "hh" "o"
#define SCNo16 "h" "o"
#define SCNo32 "" "o"
#define SCNo64 "l" "o"
#define SCNoLEAST8 "hh" "o"
#define SCNoLEAST16 "h" "o"
#define SCNoLEAST32 "" "o"
#define SCNoLEAST64 "l" "o"
#define SCNoFAST8 __AMD64_FAST8_FMT "o"
#define SCNoFAST16 __AMD64_FAST16_FMT "o"
#define SCNoFAST32 __AMD64_FAST32_FMT "o"
#define SCNoFAST64 __AMD64_FAST64_FMT "o"
#define SCNoMAX "l" "o"
#define SCNoPTR "l" "o"

#define SCNu8 "hh" "u"
#define SCNu16 "h" "u"
#define SCNu32 "" "u"
#define SCNu64 "l" "u"
#define SCNuLEAST8 "hh" "u"
#define SCNuLEAST16 "h" "u"
#define SCNuLEAST32 "" "u"
#define SCNuLEAST64 "l" "u"
#define SCNuFAST8 __AMD64_FAST8_FMT "u"
#define SCNuFAST16 __AMD64_FAST16_FMT "u"
#define SCNuFAST32 __AMD64_FAST32_FMT "u"
#define SCNuFAST64 __AMD64_FAST64_FMT "u"
#define SCNuMAX "l" "u"
#define SCNuPTR "l" "u"

#define SCNx8 "hh" "x"
#define SCNx16 "h" "x"
#define SCNx32 "" "x"
#define SCNx64 "l" "x"
#define SCNxLEAST8 "hh" "x"
#define SCNxLEAST16 "h" "x"
#define SCNxLEAST32 "" "x"
#define SCNxLEAST64 "l" "x"
#define SCNxFAST8 __AMD64_FAST8_FMT "x"
#define SCNxFAST16 __AMD64_FAST16_FMT "x"
#define SCNxFAST32 __AMD64_FAST32_FMT "x"
#define SCNxFAST64 __AMD64_FAST64_FMT "x"
#define SCNxMAX "l" "x"
#define SCNxPTR "l" "x"

#endif /* compiler format macros */
#endif /* _AMD64_INT_FMTIO_H_ */
