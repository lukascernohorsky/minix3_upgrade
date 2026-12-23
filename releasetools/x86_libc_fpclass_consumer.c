/*
 * Link-only fixture using the target math.h declarations. The
 * extended-precision helper references are typed but never invoked.
 * No entry point or floating-point environment is installed.
 */
#include <machine/float.h>
#include <math.h>

_Static_assert(LDBL_MANT_DIG == 64, "x86 extended significand");
_Static_assert(LDBL_MAX_EXP == 16384, "x86 extended exponent");
_Static_assert(sizeof(long double) == (TEST_BITS == 32 ? 12 : 16),
    "target long double storage");

int (*const libc_fpclass_test_classify)(long double) = __fpclassifyl;
int (*const libc_fpclass_test_finite)(long double) = __isfinitel;
int (*const libc_fpclass_test_inf)(long double) = __isinfl;
int (*const libc_fpclass_test_nan)(long double) = __isnanl;
int (*const libc_fpclass_test_sign)(long double) = __signbitl;
