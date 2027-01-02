/* Exercise the header-resolved directory API in a unique private directory. */
#if defined(__minix)
#define _NETBSD_SOURCE 1
#else
#define _XOPEN_SOURCE 700
#endif
#include <sys/types.h>
#include <sys/stat.h>
#include <dirent.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>

static int entries(DIR *d)
{
    unsigned seen = 0, bit;
    struct dirent *entry;
    errno = 0;
    while ((entry = readdir(d)) != NULL) {
        if (!strcmp(entry->d_name, ".") || !strcmp(entry->d_name, "..")) continue;
        if (!strcmp(entry->d_name, "alpha")) bit = 1;
        else if (!strcmp(entry->d_name, "beta")) bit = 2;
        else if (!strcmp(entry->d_name, "sub")) bit = 4;
        else return 1;
        if (seen & bit) return 1;
        seen |= bit;
    }
    return errno != 0 || seen != 7;
}

int main(void)
{
    char path[] = "perl-dir-qa.XXXXXX", alpha[64], beta[64], sub[64];
    char expected[256];
    struct dirent *entry;
    struct stat expected_stat, actual_stat;
    DIR *d = NULL;
    long cookie;
    int fd = -1, ownedfd, rc = 1;
    int alpha_created = 0, beta_created = 0, sub_created = 0;
    if (!mkdtemp(path)) {perror("mkdtemp"); return 1;}
    snprintf(alpha, sizeof(alpha), "%s/alpha", path);
    snprintf(beta, sizeof(beta), "%s/beta", path);
    snprintf(sub, sizeof(sub), "%s/sub", path);
    fd = open(alpha, O_WRONLY | O_CREAT | O_EXCL, 0600);
    if (fd < 0) goto done;
    alpha_created = 1;
    if (close(fd)) {fd = -1; goto done;}
    fd = open(beta, O_WRONLY | O_CREAT | O_EXCL, 0600);
    if (fd < 0) goto done;
    beta_created = 1;
    if (close(fd)) {fd = -1; goto done;}
    fd = -1;
    if (mkdir(sub, 0700)) goto done;
    sub_created = 1;
    if (!(d = opendir(path))) goto done;
    if (stat(path, &expected_stat) || fstat(dirfd(d), &actual_stat) ||
        expected_stat.st_dev != actual_stat.st_dev || expected_stat.st_ino != actual_stat.st_ino) goto done;
    rc = 2;
    if (!readdir(d) || (cookie = telldir(d)) == -1 || !(entry = readdir(d))) goto done;
    if (strlen(entry->d_name) >= sizeof(expected)) goto done;
    strcpy(expected, entry->d_name);
    seekdir(d, cookie);
    if (!(entry = readdir(d)) || strcmp(entry->d_name, expected)) goto done;
    rewinddir(d);
    if (entries(d)) goto done;
    if (closedir(d)) {d = NULL; goto done;}
    d = NULL;
    rc = 3;
    fd = open(path, O_RDONLY);
    if (fd < 0 || !(d = fdopendir(fd))) goto done;
    ownedfd = fd;
    fd = -1; /* transferred to DIR */
    if (entries(d)) goto done;
    if (closedir(d)) {d = NULL; goto done;}
    d = NULL;
    errno = 0;
    if (fcntl(ownedfd, F_GETFD) != -1 || errno != EBADF) goto done;
    rc = 0;
done:
    if (d && closedir(d)) rc = 4;
    if (fd >= 0 && close(fd)) rc = 4;
    if (alpha_created && unlink(alpha)) rc = 4;
    if (beta_created && unlink(beta)) rc = 4;
    if (sub_created && rmdir(sub)) rc = 4;
    if (rmdir(path)) rc = 4;
    if (rc) fprintf(stderr, "PERL_DIRECTORY_LIBC_FAILED stage=%d errno=%d\n", rc, errno);
    else puts("PERL_HEADER_RESOLVED_DIRECTORY_OK opendir/readdir/seek/tell/rewind/close/dirfd/fdopendir");
    return rc;
}
