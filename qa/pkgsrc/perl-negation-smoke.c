/* Exercise exact upstream macros via the generated Perl configuration.
 * Load volatile source values first: ASSUME requires a side-effect-free
 * operand, so volatile accesses must not be passed directly to it. */
#include "EXTERN.h"
#include "perl.h"
int main(void)
{
    volatile UV inputs[] = {0, 7, 8, 42, 343, ABS_IV_MIN};
    UV a = inputs[0], b = inputs[1], c = inputs[2], d = inputs[3], e = inputs[4], f = inputs[5];
    volatile IV zero = NEGATE_2IV(a), small = NEGATE_2IV(b), crossover = NEGATE_2IV(c);
    volatile IV product = NEGATE_2IV(d), power = NEGATE_2IV(e), minimum = NEGATE_2IV(f);
    IV stored_minimum = minimum, stored_product = product;
    if (zero != 0 || small != -7 || crossover != -8 || product != -42 || power != -343 || minimum != IV_MIN || (long long)minimum != (long long)IV_MIN)
        return 1;
    if (NEGATE_2UV(stored_minimum) != f || NEGATE_2UV(stored_product) != d)
        return 2;
    return 0;
}
