/* Compile the production dump loop with an in-memory sink and fake pages. */
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/types.h>
typedef uintptr_t vir_bytes, phys_bytes;
typedef unsigned char u8_t;
typedef struct { uintptr_t p_vaddr, p_memsz, p_filesz; } Elf_Phdr;
struct filp { unsigned char data[64]; size_t used; };
static struct { int fp_endpoint; } process, *fp = &process;
enum { CLICK_SIZE = 8, SELF = 0, OK = 0 };
static struct { vir_bytes addr; phys_bytes len; } copies[8];
static size_t copy_count;

static int sys_datacopy_try(int from, vir_bytes addr, int to, vir_bytes dst,
    phys_bytes len)
{
    (void)from;
    (void)to;
    if (copy_count >= sizeof(copies)/sizeof(copies[0])) __builtin_trap();
    copies[copy_count].addr = addr;
    copies[copy_count++].len = len;
    if (addr == 16 || addr == 32) return -1;
    memset((void *)dst, (unsigned char)addr, len);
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
    const vir_bytes high = UINT64_C(0x100000000);
    Elf_Phdr segments[] = {
        {0, 0, 0}, {8, 24, 24}, {32, 8, 3}, {40, 8, 0}, {high+48, 16, 5}
    };
    const vir_bytes expected_addr[] = {8, 16, 24, 32, high+48};
    const phys_bytes expected_len[] = {8, 8, 8, 3, 5};
    _Static_assert(sizeof(vir_bytes)==8, "host LP64 fixture");
    dump_segments(&sink, segments, 5);
    if (sink.used != 32) {
        fprintf(stderr, "expected 32 segment bytes, got %zu\n", sink.used);
        return 1;
    }
    if (copy_count != sizeof(expected_addr)/sizeof(expected_addr[0])) return 3;
    for (size_t i = 0; i < copy_count; i++) {
        if (copies[i].addr != expected_addr[i] ||
            copies[i].len != expected_len[i]) return 4;
    }
    for (unsigned i = 0; i < sink.used; i++) {
        unsigned expected = i < 8 ? 8 : i < 16 ? 0 : i < 24 ? 24 : i < 27 ? 0 : 48;
        if (sink.data[i] != expected) return 2;
    }
    return 0;
}
