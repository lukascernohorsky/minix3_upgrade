/* Native prerequisite: ordinary filesystem, POSIX clocks, local descriptors,
 * and actual OS random device. No network, substitute RNG or seed injection. */
#define _POSIX_C_SOURCE 200809L
#include <sys/types.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <poll.h>
#include <time.h>
#include <unistd.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

int main(void)
{
    struct timespec now;
    struct stat st;
    unsigned char data[32];
    size_t off = 0;
    int fd;
    int pipefd[2];
    struct pollfd pfd;
    char byte;
    char *s = strdup("MINIX POSIX");
    if (!s || strcmp(s, "MINIX POSIX") || clock_gettime(CLOCK_REALTIME, &now))
        return 1;
    free(s);
    if (pipe(pipefd) || write(pipefd[1], "x", 1) != 1) return 5;
    pfd.fd = pipefd[0]; pfd.events = POLLIN; pfd.revents = 0;
    if (poll(&pfd, 1, 0) != 1 || !(pfd.revents & POLLIN) ||
        read(pipefd[0], &byte, 1) != 1 || byte != 'x' ||
        close(pipefd[0]) || close(pipefd[1])) return 6;
    fd = open("/dev/urandom", O_RDONLY);
    if (fd < 0 || fstat(fd, &st) || !S_ISCHR(st.st_mode))
        return 2;
    while (off < sizeof(data)) {
        ssize_t n = read(fd, data + off, sizeof(data) - off);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return 3;
        off += (size_t)n;
    }
    if (close(fd)) return 4;
    puts("OPENSSL_NATIVE_C99_POSIX_OS_RANDOM_OK");
    return 0;
}
