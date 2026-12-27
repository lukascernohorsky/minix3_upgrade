/* A ring-3 diagnostic monitor, independent of the POSIX shell and VFS.
 * All output travels through the same write/IPC path as bin/echo. */
#include "pair.h"
#include <string.h>
#include <unistd.h>

static void output(const char *s)
{
    char bytes[128];
    size_t n = 0;
    while (*s && n < sizeof(bytes)) bytes[n++] = *s++;
    if (*s || (n && write(1,bytes,n) != (ssize_t)n)) __builtin_trap();
}

static void number(unsigned long value)
{
    char buf[24], *p = buf + sizeof(buf);
    *--p = 0;
    do {
        *--p = '0' + value%10;
        value /= 10;
    } while (value);
    output(p);
}

_Noreturn void monitor(void)
{
    output("MINIX amd64 diagnostic monitor\n");
    for (;;) {
        char line[96];
        unsigned n = 0, overflow = 0;
        output("amd64> ");
        for (;;) {
            int c = trap(BOOT_GETC,0);
            if (c == '\r' || c == '\n') break;
            if (overflow) continue;
            if ((c == 8 || c == 127) && n) {
                --n;
                output("\b \b");
            } else if (c >= 32 && c <= 126) {
                if (n == sizeof(line)-1) overflow = 1;
                else {
                    line[n++] = c;
                    char b[2] = {c,0};
                    output(b);
                }
            }
        }
        line[n] = 0;
        output("\n");
        if (overflow) output("line too long\n");
        else if (!n) continue;
        else if (!strcmp(line,"help")) output("help echo ps ticks halt\n");
        else if (!strcmp(line,"ticks")) {
            number(trap(BOOT_TICKS,0));
            output(" ticks\n");
        } else if (!strcmp(line,"ps")) {
            for (unsigned i = 0; i < 2; ++i) {
                struct boot_stat st = {0};
                st.index = i;
                if (trap(BOOT_STAT,(uintptr_t)&st)) __builtin_trap();
                number(st.endpoint);
                output(" ");
                output(st.name);
                output(st.waiting ? " receiving\n" : " runnable\n");
            }
        } else if (!strcmp(line,"halt")) {
            trap(BOOT_HALT,0);
            __builtin_trap();
        } else if (n >= 5 && line[0]=='e' && line[1]=='c' &&
            line[2]=='h' && line[3]=='o' && line[4]==' ') {
            output(line+5);
            output("\n");
        } else output("unknown command\n");
    }
}
