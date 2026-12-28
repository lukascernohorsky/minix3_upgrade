/*
 * Host-only qualification fixture. Generate a fresh random password and
 * salt, emit only the bcrypt verifier to the caller's private file.
 * No usable password is retained: this trial checks the filesystem and
 * boot prefix, not live console authentication.
 */
#define _GNU_SOURCE
#include <crypt.h>
#include <sys/random.h>
#include <stdio.h>
#include <string.h>
int
main(void)
{
    unsigned char random_bytes[32];
    char salt[CRYPT_GENSALT_OUTPUT_SIZE], password[33];
    struct crypt_data state = {0};
    if (getrandom(random_bytes, sizeof(random_bytes), 0) !=
        (ssize_t)sizeof(random_bytes))
        return 1;
    for (size_t i = 0; i < 16; ++i)
        snprintf(password + 2*i, 3, "%02x", random_bytes[i]);
    if (!crypt_gensalt_rn("$2a$", 12, (char *)random_bytes + 16, 16,
        salt, sizeof(salt)))
        return 2;
    char *hash = crypt_r(password, salt, &state);
    if (!hash || strlen(hash) != 60 || strncmp(hash, "$2a$12$", 7))
        return 3;
    if (fputs(hash, stdout) < 0 || putchar('\n') == EOF || fflush(stdout))
        return 4;
    return 0;
}
