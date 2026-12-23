/* Ordinary host smoke using the archive-linked target objects.
 * Inputs have nonzero denominators and representable quotients.
 */
#include <stdlib.h>
#include <inttypes.h>

extern div_t (*const libc_division_test_int)(int, int);
extern ldiv_t (*const libc_division_test_long)(long, long);
extern lldiv_t (*const libc_division_test_ll)(long long, long long);
extern imaxdiv_t (*const libc_division_test_max)(intmax_t, intmax_t);

int main(void)
{
    div_t d = libc_division_test_int(-17, 5);
    ldiv_t l = libc_division_test_long(5000000003L, 10L);
    lldiv_t ll = libc_division_test_ll(-9000000007LL, 10LL);
    imaxdiv_t im = libc_division_test_max(INTMAX_C(7000000003), -INTMAX_C(10));

    if (d.quot != -3 || d.rem != -2 || l.quot != 500000000L || l.rem != 3)
        return 1;
    if (ll.quot != -900000000LL || ll.rem != -7 ||
        im.quot != -INTMAX_C(700000000) || im.rem != 3)
        return 2;
    d = libc_division_test_int(0, 7);
    if (d.quot != 0 || d.rem != 0)
        return 3;
    return 0;
}
