/*
 * Ordinary regular-file mmap acceptance test for native x86 MINIX.
 * Run as an unprivileged user in a private writable test directory.
 * Uses only its own disposable regular file and standard VM interfaces.
 */
#include <sys/types.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int
transfer(int fd, unsigned char *buf, size_t count, int writing)
{
    while (count != 0) {
        ssize_t n = writing ? write(fd, buf, count) : read(fd, buf, count);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return -1;
        buf += n;
        count -= (size_t)n;
    }
    return 0;
}

static int
wait_ok(pid_t pid)
{
    int status;
    pid_t got;
    if (pid < 0) return 0;
    do { got = waitpid(pid, &status, 0); } while (got < 0 && errno == EINTR);
    return got == pid && WIFEXITED(status) && WEXITSTATUS(status) == 0;
}

int
main(int argc, char **argv)
{
    if (argc == 2 && !strcmp(argv[1], "--exec-child")) return 0;
    if (argc != 1) return 2;
    /* The caller provides a private directory. O_EXCL avoids any RNG
     * dependency in the early native installer root and refuses reuse. */
    const char path[] = ".file-mmap-fixture";
    int fd = -1, rc = 1, made = 0;
    unsigned char *expected = NULL, *actual = NULL;
    unsigned char *a = MAP_FAILED, *b = MAP_FAILED, *peer = MAP_FAILED;
    unsigned char *span = MAP_FAILED;
    size_t span_len = 0;
    const char *stage = "page size";
    long page = sysconf(_SC_PAGESIZE);
    if (page <= 0 || page > 65536) goto done;
    size_t n = (size_t)page;
    stage = "allocate fixture";
    expected = malloc(2*n);
    actual = malloc(2*n);
    if (!expected || !actual) goto done;
    for (size_t i = 0; i < 2*n; ++i)
        expected[i] = (unsigned char)((i % 251u + i/n) % 251u);
    stage = "create fixture";
    fd = open(path, O_CREAT|O_EXCL|O_RDWR, 0600);
    if (fd < 0) goto done;
    made = 1;
    stage = "write fixture";
    if (transfer(fd, expected, 2*n, 1)) goto done;
    stage = "fsync fixture";
    if (fsync(fd)) goto done;
    stage = "close fixture";
    if (close(fd)) { fd = -1; goto done; }
    fd = -1;
    for (unsigned round = 0; round < 8; ++round) {
        stage = "open read-only file";
        fd = open(path, O_RDONLY);
        if (fd < 0) goto done;
        stage = "set original seek position";
        if (lseek(fd, (off_t)(n/2), SEEK_SET) != (off_t)(n/2)) goto done;
        stage = "shared read-only first page";
        a = mmap(NULL, n, PROT_READ, MAP_SHARED, fd, 0);
        if (a == MAP_FAILED || memcmp(a, expected, n)) goto done;
        stage = "second read-only view of the same file page";
        peer = mmap(NULL, n, PROT_READ, MAP_SHARED, fd, 0);
        if (peer == MAP_FAILED) goto done;
        /* Leave peer untouched until after close/fork, so the lazy
         * view and the already populated view share one backing file. */
        stage = "private read-only second page";
        b = mmap(NULL, n, PROT_READ, MAP_PRIVATE, fd, (off_t)n);
        if (b == MAP_FAILED || memcmp(b, expected+n, n)) goto done;
        stage = "mapping preserves original descriptor position";
        if (lseek(fd, 0, SEEK_CUR) != (off_t)(n/2)) goto done;
        stage = "close while mappings remain live";
        if (close(fd)) { fd = -1; goto done; }
        fd = -1;
        if (memcmp(a, expected, n) || memcmp(b, expected+n, n)) goto done;
        stage = "fork after descriptor close";
        if (round == 0) {
            pid_t pid = fork();
            if (pid == 0) _exit(memcmp(a, expected, n) ||
                memcmp(peer, expected, n) || memcmp(b, expected+n, n));
            if (!wait_ok(pid)) goto done;
        }
        stage = "unmap first";
        if (munmap(a, n)) goto done;
        a = MAP_FAILED;
        stage = "remaining shared view after first unmap";
        if (memcmp(peer, expected, n) || munmap(peer, n)) goto done;
        peer = MAP_FAILED;
        stage = "unmap second";
        if (munmap(b, n)) goto done;
        b = MAP_FAILED;
    }
    stage = "map two-page read-only region";
    fd = open(path, O_RDONLY);
    if (fd < 0) goto done;
    span = mmap(NULL, 2*n, PROT_READ, MAP_SHARED, fd, 0);
    if (span == MAP_FAILED) goto done;
    span_len = 2*n;
    /* Leave the second page untouched until after prefix removal; it
     * must retain its original file offset, even after close. */
    if (memcmp(span, expected, n)) goto done;
    stage = "close before prefix unmap";
    if (close(fd)) { fd = -1; goto done; }
    fd = -1;
    stage = "unmap first page of two-page region";
    if (munmap(span, n)) goto done;
    span += n;
    span_len = n;
    stage = "read retained page at its original file offset";
    if (memcmp(span, expected+n, n)) goto done;
    stage = "unmap retained page";
    if (munmap(span, n)) goto done;
    span = MAP_FAILED;
    span_len = 0;
    stage = "private writable mapping";
    fd = open(path, O_RDONLY);
    if (fd < 0) goto done;
    a = mmap(NULL, n, PROT_READ|PROT_WRITE, MAP_PRIVATE, fd, 0);
    if (a == MAP_FAILED || memcmp(a, expected, n)) goto done;
    a[0] ^= 0x55;
    a[n-1] ^= 0x33;
    if (a[0] != (unsigned char)(expected[0]^0x55) ||
        a[n-1] != (unsigned char)(expected[n-1]^0x33)) goto done;
    stage = "fork private copy isolation";
    pid_t pid = fork();
    if (pid == 0) {
        if (a[0] != (unsigned char)(expected[0]^0x55)) _exit(1);
        a[0] = expected[0];
        _exit(a[0] != expected[0]);
    }
    if (!wait_ok(pid) || a[0] != (unsigned char)(expected[0]^0x55)) goto done;
    stage = "exec with a live private mapping";
    pid = fork();
    if (pid == 0) {
        char *const child_argv[] = { argv[0], "--exec-child", NULL };
        execv(argv[0], child_argv);
        _exit(1);
    }
    if (!wait_ok(pid) || a[0] != (unsigned char)(expected[0]^0x55)) goto done;
    stage = "private writes must not change file";
    if (lseek(fd, 0, SEEK_SET) != 0 ||
        transfer(fd, actual, 2*n, 0) ||
        memcmp(expected, actual, 2*n)) goto done;
    stage = "unmap private";
    if (munmap(a, n)) goto done;
    a = MAP_FAILED;
    if (close(fd)) { fd = -1; goto done; }
    fd = -1;
    rc = 0;
done:
    if (rc) {
        /* A direct write avoids relying on stdio allocation to report
         * a possible allocator or mapping failure. */
        if (write(STDERR_FILENO, stage, strlen(stage)) != (ssize_t)strlen(stage) ||
            write(STDERR_FILENO, "\n", 1) != 1) rc = 1;
    }
    if (a != MAP_FAILED && munmap(a, (size_t)page)) rc = 1;
    if (b != MAP_FAILED && munmap(b, (size_t)page)) rc = 1;
    if (peer != MAP_FAILED && munmap(peer, (size_t)page)) rc = 1;
    if (span != MAP_FAILED && munmap(span, span_len)) rc = 1;
    if (fd >= 0 && close(fd)) rc = 1;
    if (made && unlink(path)) rc = 1;
    free(actual);
    free(expected);
    if (rc == 0) puts("PASS: file-backed read-only and private mappings, file offsets, close lifetime, fork isolation, exec, unmap and unchanged backing file");
    return rc;
}
