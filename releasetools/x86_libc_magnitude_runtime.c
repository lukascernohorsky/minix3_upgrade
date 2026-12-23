/* Ordinary host smoke using the archive-linked target objects.
 * Inputs have representable magnitudes under the C API contract.
 */
#include <inttypes.h>

extern int (*const libc_magnitude_test_int)(int);
extern long (*const libc_magnitude_test_long)(long);
extern long long (*const libc_magnitude_test_ll)(long long);
extern intmax_t (*const libc_magnitude_test_max)(intmax_t);

int main(void)
{
    if (libc_magnitude_test_int(-17) != 17 ||
        libc_magnitude_test_int(17) != 17 ||
        libc_magnitude_test_int(0) != 0 ||
        libc_magnitude_test_long(-5000000000L) != 5000000000L ||
        libc_magnitude_test_long(25L) != 25L ||
        libc_magnitude_test_long(0L) != 0)
        return 1;

    if (libc_magnitude_test_ll(-9000000000LL) != 9000000000LL ||
        libc_magnitude_test_ll(44LL) != 44LL ||
        libc_magnitude_test_ll(0LL) != 0 ||
        libc_magnitude_test_max(-INTMAX_C(7000000000)) != INTMAX_C(7000000000) ||
        libc_magnitude_test_max(INTMAX_C(9)) != INTMAX_C(9) ||
        libc_magnitude_test_max(0) != 0)
        return 2;
    return 0;
}
