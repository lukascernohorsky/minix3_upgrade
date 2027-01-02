/* Host-only qualification fixture. Generate a fresh random password and
 * salt, emit only the bcrypt verifier to stdout. The default retains no
 * usable password. The optional exclusive, private file is consumed once
 * by the bootqa console qualification in a disposable, isolated guest. */
#define _GNU_SOURCE
#include <crypt.h>
#include <sys/random.h>
#include <stdio.h>
#include <string.h>
#include <fcntl.h>
#include <unistd.h>
int
main(int argc,char **argv)
{
    unsigned char random_bytes[32];
    char salt[CRYPT_GENSALT_OUTPUT_SIZE], password[33];
    struct crypt_data state = {0};
    if (argc!=1 && argc!=2) return 2;
    if (getrandom(random_bytes, sizeof(random_bytes), 0) !=
        (ssize_t)sizeof(random_bytes)) return 1;
    for (size_t i = 0; i < 16; ++i)
        snprintf(password + 2*i, 3, "%02x", random_bytes[i]);
    if (!crypt_gensalt_rn("$2a$", 12, (char *)random_bytes + 16, 16,
        salt, sizeof(salt))) return 2;
    char *hash = crypt_r(password, salt, &state);
    if (!hash || strlen(hash) != 60 || strncmp(hash, "$2a$12$", 7)) return 3;
    if (argc==2) {
        int fd=open(argv[1],O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0600);
        if(fd<0) return 4;
        ssize_t n=write(fd,password,32);
        int closed=close(fd);
        if(n!=32 || closed) return 4;
    }
    /* The private password is never printed. */
    if (fputs(hash, stdout) < 0 || putchar('\n') == EOF || fflush(stdout)) return 4;
    explicit_bzero(password,sizeof(password));
    explicit_bzero(random_bytes,sizeof(random_bytes));
    return 0;
}
