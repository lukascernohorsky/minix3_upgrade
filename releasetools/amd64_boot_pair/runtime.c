/* Freestanding subset used only for the fixed echo executable. */
#include "pair.h"
#include <stdarg.h>
#include <stdio.h>
#include <unistd.h>
#include <locale.h>
#include <string.h>

__asm__(".pushsection .rodata\n.globl stdout\nstdout: .quad 0\n.popsection");
void setprogname(const char *s) { (void)s; }
char *setlocale(int cat, const char *s) { (void)cat; (void)s; return "C"; }
int fflush(FILE *f) { (void)f; return 0; }
int ferror(FILE *f) { (void)f; return 0; }
void *memset(void *p, int value, size_t n)
{
    while (n) ((unsigned char *)p)[--n] = value;
    return p;
}
int strcmp(const char *a, const char *b)
{
    while (*a && *a == *b) { a++; b++; }
    return (unsigned char)*a - (unsigned char)*b;
}
_Noreturn void exit(int code)
{
    trap(BOOT_EXIT, code);
    __builtin_trap();
}
int _syscall(int dst, int type, message *m)
{
    if (dst != VFS_PROC_NR || type != VFS_WRITE) exit(1);
    m->m_type = type;
    return (int)trap(BOOT_WRITE, (uintptr_t)m);
}
int putchar(int c)
{
    unsigned char b = c;
    if (write(1, &b, 1) != 1) exit(1);
    return b;
}
int printf(const char *format, ...)
{
    if (strcmp(format, "%s")) exit(1);
    va_list ap;
    va_start(ap, format);
    const char *s = va_arg(ap, const char *);
    va_end(ap);
    size_t n = 0;
    while (s[n]) ++n;
    if (write(1, s, n) != (ssize_t)n) exit(1);
    return (int)n;
}
