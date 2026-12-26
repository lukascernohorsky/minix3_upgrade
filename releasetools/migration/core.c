/* Compile the production dump loop with an in-memory sink and fake pages. */
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/types.h>
typedef uintptr_t vir_bytes, phys_bytes;
typedef unsigned char u8_t;
typedef struct { uintptr_t p_vaddr, p_memsz; } Elf_Phdr;
struct filp { unsigned char data[64]; size_t used; };
static struct { int fp_endpoint; } process, *fp = &process;
enum { CLICK_SIZE = 8, SELF = 0, OK = 0 };

static int sys_datacopy_try(int from, vir_bytes addr, int to, vir_bytes dst,
    phys_bytes len)
{
    (void)from;
    (void)to;
    if (addr == 16 || addr == 32) return -1;
    memset((void *)dst, (int)addr, len);
    return OK;
}

static void write_buf(struct filp *f, char *buf, size_t n)
{
    if (n > sizeof(f->data) - f->used) __builtin_trap();
    memcpy(f->data + f->used, buf, n);
    f->used += n;
}

#include "dump.inc"

int main(void)
{
    struct filp sink = {0};
    Elf_Phdr segments[] = {{0, 0}, {8, 24}, {32, 3}, {48, 5}};
    dump_segments(&sink, segments, 4);
    if (sink.used != 32) {
        fprintf(stderr, "expected 32 segment bytes, got %zu\n", sink.used);
        return 1;
    }
    for (unsigned i = 0; i < sink.used; i++) {
        unsigned expected = i < 8 ? 8 : i < 16 ? 0 : i < 24 ? 24 : i < 27 ? 0 : 48;
        if (sink.data[i] != expected) return 2;
    }
    return 0;
}
