/*
 * Host-only test of the actual MINIX allocator's page-query error path.
 * The object is renamed so it cannot interpose on the host allocator.
 * No successful allocation or target system call is attempted.
 */
#include <errno.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/types.h>
#include <unistd.h>

extern void *qa_malloc(size_t);
extern int qa_posix_memalign(void **, size_t, size_t);
static int page_result;
static unsigned queries;

int *qa_errno(void) { return &errno; }
int qa_getpagesize(void) { queries++; errno = EIO; return page_result; }

/* These must never be reached on a failed page-size query. */
int qa_brk(void *p) { (void)p; abort(); }
void *qa_sbrk(ptrdiff_t n) { (void)n; abort(); }
ssize_t qa_readlink(const char *p, char *b, size_t n)
{ (void)p; (void)b; (void)n; abort(); }
const char *qa_getprogname(void) { abort(); }
int qa_issetugid(void) { abort(); }
void *qa_mmap(void *p, size_t n, int a, int b, int c, off_t d)
{ (void)p; (void)n; (void)a; (void)b; (void)c; (void)d; abort(); }
int qa_munmap(void *p, size_t n) { (void)p; (void)n; abort(); }

int
main(void)
{
    static const int invalid[] = {-1, 0, 1, 16, 3000};
    size_t i;
    char marker;
    alarm(5);
    for (i = 0; i < sizeof(invalid)/sizeof(invalid[0]); i++) {
        void *out = &marker;
        unsigned before = queries;
        page_result = invalid[i];
        errno = 0;
        if (qa_malloc(32) != NULL || errno != ENOMEM ||
            queries != before + 1)
            return 1;
        errno = EDOM;
        if (qa_posix_memalign(&out, 16, 32) != ENOMEM ||
            out != &marker || errno != EDOM || queries != before + 2)
            return 2;
    }
    puts("PASS: actual allocator rejects five invalid page sizes without allocating or hanging");
    return 0;
}
