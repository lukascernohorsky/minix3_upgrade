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

/* Keep diagnostics separate from the acceptance result.  Write the phase
 * before each ordinary operation, so a failed read that terminates the
 * process still leaves an exact last phase in the private log. */
static void
trace_line(const char *text)
{
    size_t n = strlen(text);
    while (n > 0) {
        ssize_t got = write(STDERR_FILENO, text, n);
        if (got < 0 && errno == EINTR) continue;
        if (got <= 0) return;
        text += got;
        n -= (size_t)got;
    }
}

static void
trace_errno(int error)
{
    char line[48];
    int n = snprintf(line, sizeof(line), "MMAPQA_ERRNO_%d\n", error);
    if (error > 0 && error <= 999 && n > 0 && (size_t)n < sizeof(line))
        trace_line(line);
}

#define STAGE(id, description) do { \
    stage = description; \
    trace_line("MMAPQA_STAGE_" #id "\n"); \
} while (0)

static int
transfer(int fd, unsigned char *buf, size_t count, int writing)
{
    while (count != 0) {
        ssize_t n = writing ? write(fd, buf, count) : read(fd, buf, count);
        if (n < 0 && errno == EINTR) continue;
        if (n < 0) return -1;
        if (n == 0) { errno = EIO; return -1; }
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
    if (pid < 0) { trace_errno(errno); return 0; }
    do { got = waitpid(pid, &status, 0); } while (got < 0 && errno == EINTR);
    if (got < 0) { trace_errno(errno); return 0; }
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
    const char *stage;
    STAGE(PAGE_SIZE, "page size");
    long page = sysconf(_SC_PAGESIZE);
    if (page <= 0 || page > 65536) goto done;
    size_t n = (size_t)page;
    STAGE(ALLOC, "allocate fixture");
    expected = malloc(2*n);
    actual = malloc(2*n);
    if (!expected || !actual) goto done;
    for (size_t i = 0; i < 2*n; ++i)
        expected[i] = (unsigned char)((i % 251u + i/n) % 251u);
    STAGE(CREATE, "create fixture");
    fd = open(path, O_CREAT|O_EXCL|O_RDWR, 0600);
    if (fd < 0) { trace_errno(errno); goto done; }
    made = 1;
    STAGE(WRITE_FIXTURE, "write fixture");
    if (transfer(fd, expected, 2*n, 1)) { trace_errno(errno); goto done; }
    STAGE(FSYNC, "fsync fixture");
    if (fsync(fd)) { trace_errno(errno); goto done; }
    STAGE(CLOSE_FIXTURE, "close fixture");
    if (close(fd)) { trace_errno(errno); fd = -1; goto done; }
    fd = -1;
    for (unsigned round = 0; round < 8; ++round) {
        STAGE(OPEN, "open read-only file");
        fd = open(path, O_RDONLY);
        if (fd < 0) { trace_errno(errno); goto done; }
        STAGE(SEEK_BEFORE, "set original seek position");
        off_t pos = lseek(fd, (off_t)(n/2), SEEK_SET);
        if (pos == (off_t)-1) { trace_errno(errno); goto done; }
        if (pos != (off_t)(n/2)) goto done;
        STAGE(SHARED_CALL, "shared read-only first page");
        a = mmap(NULL, n, PROT_READ, MAP_SHARED, fd, 0);
        if (a == MAP_FAILED) { trace_errno(errno); goto done; }
        STAGE(SHARED_READ, "shared read-only first page contents");
        if (memcmp(a, expected, n)) goto done;
        STAGE(PEER_CALL, "second read-only view of the same file page");
        peer = mmap(NULL, n, PROT_READ, MAP_SHARED, fd, 0);
        if (peer == MAP_FAILED) { trace_errno(errno); goto done; }
        /* Leave peer untouched until after close/fork, so the lazy
         * view and the already populated view share one backing file. */
        STAGE(PRIVATE_CALL, "private read-only second page");
        b = mmap(NULL, n, PROT_READ, MAP_PRIVATE, fd, (off_t)n);
        if (b == MAP_FAILED) { trace_errno(errno); goto done; }
        STAGE(PRIVATE_READ, "private read-only second page contents");
        if (memcmp(b, expected+n, n)) goto done;
        STAGE(SEEK_AFTER, "mapping preserves original descriptor position");
        pos = lseek(fd, 0, SEEK_CUR);
        if (pos == (off_t)-1) { trace_errno(errno); goto done; }
        if (pos != (off_t)(n/2)) goto done;
        STAGE(CLOSE_LIVE, "close while mappings remain live");
        if (close(fd)) { trace_errno(errno); fd = -1; goto done; }
        fd = -1;
        STAGE(READ_AFTER_CLOSE, "read shared and private contents after close");
        if (memcmp(a, expected, n) || memcmp(b, expected+n, n)) goto done;
        STAGE(FORK_SHARED, "fork after descriptor close");
        if (round == 0) {
            pid_t pid = fork();
            if (pid == 0) _exit(memcmp(a, expected, n) ||
                memcmp(peer, expected, n) || memcmp(b, expected+n, n));
            if (!wait_ok(pid)) goto done;
        }
        STAGE(UNMAP_FIRST, "unmap first");
        if (munmap(a, n)) { trace_errno(errno); goto done; }
        a = MAP_FAILED;
        STAGE(PEER_READ, "remaining shared view after first unmap");
        if (memcmp(peer, expected, n)) goto done;
        STAGE(UNMAP_PEER, "unmap peer");
        if (munmap(peer, n)) { trace_errno(errno); goto done; }
        peer = MAP_FAILED;
        STAGE(UNMAP_SECOND, "unmap second");
        if (munmap(b, n)) { trace_errno(errno); goto done; }
        b = MAP_FAILED;
    }
    STAGE(SPAN_OPEN, "map two-page read-only region");
    fd = open(path, O_RDONLY);
    if (fd < 0) { trace_errno(errno); goto done; }
    STAGE(SPAN_CALL, "map two-page read-only region");
    span = mmap(NULL, 2*n, PROT_READ, MAP_SHARED, fd, 0);
    if (span == MAP_FAILED) { trace_errno(errno); goto done; }
    span_len = 2*n;
    /* Leave the second page untouched until after prefix removal; it
     * must retain its original file offset, even after close. */
    STAGE(SPAN_READ_FIRST, "read first page of two-page region");
    if (memcmp(span, expected, n)) goto done;
    STAGE(SPAN_CLOSE, "close before prefix unmap");
    if (close(fd)) { trace_errno(errno); fd = -1; goto done; }
    fd = -1;
    STAGE(SPAN_UNMAP_PREFIX, "unmap first page of two-page region");
    if (munmap(span, n)) { trace_errno(errno); goto done; }
    span += n;
    span_len = n;
    STAGE(SPAN_READ_RETAINED, "read retained page at its original file offset");
    if (memcmp(span, expected+n, n)) goto done;
    STAGE(SPAN_UNMAP_RETAINED, "unmap retained page");
    if (munmap(span, n)) { trace_errno(errno); goto done; }
    span = MAP_FAILED;
    span_len = 0;
    STAGE(COW_OPEN, "private writable mapping");
    fd = open(path, O_RDONLY);
    if (fd < 0) { trace_errno(errno); goto done; }
    STAGE(COW_CALL, "private writable mapping");
    a = mmap(NULL, n, PROT_READ|PROT_WRITE, MAP_PRIVATE, fd, 0);
    if (a == MAP_FAILED) { trace_errno(errno); goto done; }
    STAGE(COW_READ, "private writable mapping initial contents");
    if (memcmp(a, expected, n)) goto done;
    STAGE(COW_WRITE, "private writable mapping write/readback");
    a[0] ^= 0x55;
    a[n-1] ^= 0x33;
    if (a[0] != (unsigned char)(expected[0]^0x55) ||
        a[n-1] != (unsigned char)(expected[n-1]^0x33)) goto done;
    STAGE(FORK_PRIVATE, "fork private copy isolation");
    pid_t pid = fork();
    if (pid == 0) {
        if (a[0] != (unsigned char)(expected[0]^0x55)) _exit(1);
        a[0] = expected[0];
        _exit(a[0] != expected[0]);
    }
    if (!wait_ok(pid) || a[0] != (unsigned char)(expected[0]^0x55)) goto done;
    STAGE(EXEC_PRIVATE, "exec with a live private mapping");
    pid = fork();
    if (pid == 0) {
        char *const child_argv[] = { argv[0], "--exec-child", NULL };
        execv(argv[0], child_argv);
        _exit(1);
    }
    if (!wait_ok(pid) || a[0] != (unsigned char)(expected[0]^0x55)) goto done;
    STAGE(FILE_READBACK, "private writes must not change file");
    off_t pos = lseek(fd, 0, SEEK_SET);
    if (pos == (off_t)-1) { trace_errno(errno); goto done; }
    if (pos != 0) goto done;
    if (transfer(fd, actual, 2*n, 0)) { trace_errno(errno); goto done; }
    if (memcmp(expected, actual, 2*n)) goto done;
    STAGE(UNMAP_PRIVATE, "unmap private");
    if (munmap(a, n)) { trace_errno(errno); goto done; }
    a = MAP_FAILED;
    if (close(fd)) { trace_errno(errno); fd = -1; goto done; }
    fd = -1;
    rc = 0;
done:
    if (rc) {
        /* A direct write avoids relying on stdio allocation to report
         * a possible allocator or mapping failure. */
        if (write(STDERR_FILENO, stage, strlen(stage)) != (ssize_t)strlen(stage) ||
            write(STDERR_FILENO, "\n", 1) != 1) rc = 1;
    }
    if (!rc) STAGE(CLEANUP, "cleanup");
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
