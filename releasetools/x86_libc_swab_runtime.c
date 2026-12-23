/* Ordinary host smoke using the archive-linked target object. */
#include <sys/types.h>

extern void (*const libc_swab_test_pairs)(const void *, void *, ssize_t);

int main(void)
{
    const char input[] = {'A', 'B', 'C', 'D', 'E'};
    char output[] = {'-', '-', '-', '-', '-'};

    libc_swab_test_pairs(input, output, 4);
    if (output[0] != 'B' || output[1] != 'A' ||
        output[2] != 'D' || output[3] != 'C' || output[4] != '-')
        return 1;

    libc_swab_test_pairs(input, output, 5);
    if (output[0] != 'B' || output[1] != 'A' ||
        output[2] != 'D' || output[3] != 'C' || output[4] != '-')
        return 2;

    return 0;
}
