#ifndef AMD64_BOOT_PAIR_H
#define AMD64_BOOT_PAIR_H
#include <stdint.h>
#include <stddef.h>
#ifdef MINIX_BOOT_CORE
#include "kernel/kernel.h"
#include <minix/callnr.h>
#else
#include "wire.h"
#endif
enum { BOOT_EXIT = 0, BOOT_WRITE, BOOT_RECEIVE, BOOT_PUTC, BOOT_REPLY,
    BOOT_GETC, BOOT_TICKS, BOOT_STAT, BOOT_HALT };
struct boot_stat {
    unsigned index, endpoint, waiting;
    char name[16];
};
#ifndef MINIX_BOOT_CORE
typedef struct {
    int m_source, m_type;
    mess_lc_vfs_readwrite m_lc_vfs_readwrite;
} __attribute__((aligned(16))) message;
#endif
_Static_assert(sizeof(message) == 64 && offsetof(message, m_lc_vfs_readwrite.buf) == 16 &&
    offsetof(message, m_lc_vfs_readwrite.len) == 24, "compact AMD64 write ABI");
struct delivery {
    message msg;
    unsigned char bytes[128];
};
static inline long
trap(long op, uintptr_t arg)
{
    __asm__ volatile ("int $0xf4" : "+a"(op) : "D"(arg) : "memory", "cc");
    return op;
}
#endif
