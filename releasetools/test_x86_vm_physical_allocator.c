/* Host Linux freestanding fixture for actual VM allocator on both widths.
 * No host libc, MINIX kernel calls, or replacement physical bitmap. */
#include <minix/type.h>
#include <minix/const.h>
#include <minix/syslib.h>
#include <minix/sysutil.h>
#include <string.h>
#include "vm.h"
#include "proto.h"

int total_pages;
static struct memory memory[NR_MEMS];
static __dead void
finish(int status)
{
#if defined(__i386__)
    __asm__ volatile ("int $0x80" :: "a"(1), "b"(status) : "memory");
#else
    __asm__ volatile ("syscall" :: "a"(60), "D"((long)status) : "rcx", "r11", "memory");
#endif
    __builtin_unreachable();
}
/* Supply the freestanding symbol even with fortified host headers. */
#undef memset
void *memset(void *s, int c, size_t n)
{
    volatile unsigned char *p = s;
    for (size_t i = 0; i < n; ++i) p[i] = (unsigned char)c;
    return s;
}
int cache_freepages(int pages) { (void)pages; return 0; }
int sys_memset(endpoint_t who, unsigned long pattern, phys_bytes base,
    phys_bytes bytes)
{
    (void)who; (void)pattern; (void)base; (void)bytes;
    finish(99);
}
void panic(const char *fmt, ...) { (void)fmt; finish(98); }
void __assert13(const char *file, int line, const char *func, const char *expr);
void __assert13(const char *file, int line, const char *func, const char *expr)
{ (void)file; (void)line; (void)func; (void)expr; finish(97); }
#define CHECK(e) do { if (!(e)) finish(__LINE__); } while (0)
static int
free_count(void)
{
    int nodes, pages, largest;
    memstats(&nodes, &pages, &largest);
    return pages;
}
void _start(void);
void
_start(void)
{
    memory[0].base = 128;
    memory[0].size = 16;
    mem_init(memory);
    CHECK(free_count() == 16);
    phys_clicks first = alloc_mem(8, PAF_CONTIG);
    CHECK(first == 136 && free_count() == 8);
    free_mem(first, 8);
    /* Scan starts from last allocation at 136 and takes 129..136. */
    phys_clicks second = alloc_mem(8, PAF_CONTIG);
    CHECK(second == 129 && free_count() == 8);
    free_mem(second, 8);
    /* Last scan at 129 sees only two pages; full scan must retry. */
    phys_clicks third = alloc_mem(8, PAF_CONTIG);
    CHECK(third == 136 && free_count() == 8);
    CHECK(alloc_mem(9, PAF_CONTIG) == NO_MEM && free_count() == 8);
    free_mem(third, 8);
    CHECK(free_count() == 16);
    finish(0);
}
