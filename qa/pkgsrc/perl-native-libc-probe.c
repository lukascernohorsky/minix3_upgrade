/* Test the actual header-resolved ABI, not raw nm symbol names. */
#define _POSIX_C_SOURCE 200809L
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <stdio.h>
int main(void)
{
    const char *name = "MINIX_PERL_QA_LIBC_ONLY";
    const char *value;
    time_t now = (time_t)-1, returned;
    if (setenv(name, "first", 1) != 0 || !(value = getenv(name)) || strcmp(value, "first")) return 1;
    if (setenv(name, "second", 1) != 0 || !(value = getenv(name)) || strcmp(value, "second")) return 2;
    if (unsetenv(name) != 0 || getenv(name) != NULL) return 3;
    returned = time(&now);
    if (returned == (time_t)-1 || returned != now || !localtime(&now)) return 4;
    printf("PERL_HEADER_RESOLVED_LIBC_OK time_t=%lu\n", (unsigned long)sizeof(time_t));
    return 0;
}
