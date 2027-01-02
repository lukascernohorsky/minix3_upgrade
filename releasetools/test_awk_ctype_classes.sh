#!/bin/sh
# Host-only regression of the actual historical awk regex lexer.
set -eu
cd "$(dirname "$0")/.."
src="$PWD/external/historical/nawk/dist"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
cd "$tmp"
# Token names used by b.c are available in the original checked-in header.
# This is a lexer fixture, not a build of the generated full parser.
cp "$src/ytab.h" awkgram.h
cat > host.h <<'HOST'
#include <stdio.h>
#include <stddef.h>
#ifndef __dead
#define __dead __attribute__((__noreturn__))
#endif
#ifndef __UNCONST
#define __UNCONST(x) ((void *)(x))
#endif
/* Declarations for unreachable historical NetBSD I/O helpers. */
size_t strlcat(char *, const char *, size_t);
int fpurge(FILE *);
HOST
cat > fixture.c <<'FIXTURE'
#include <ctype.h>
#include <limits.h>
#include <locale.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
static unsigned calls;
#define CHECKED(name) static int check_##name(int x) { if (x < 0 || x > UCHAR_MAX) exit(9); ++calls; return (name)(x); }
CHECKED(isalnum)
CHECKED(isalpha)
CHECKED(isblank)
CHECKED(iscntrl)
CHECKED(isdigit)
CHECKED(isgraph)
CHECKED(islower)
CHECKED(isprint)
CHECKED(ispunct)
CHECKED(isspace)
CHECKED(isupper)
CHECKED(isxdigit)
#undef isalnum
#undef isalpha
#undef isblank
#undef iscntrl
#undef isdigit
#undef isgraph
#undef islower
#undef isprint
#undef ispunct
#undef isspace
#undef isupper
#undef isxdigit
#define isalnum check_isalnum
#define isalpha check_isalpha
#define isblank check_isblank
#define iscntrl check_iscntrl
#define isdigit check_isdigit
#define isgraph check_isgraph
#define islower check_islower
#define isprint check_isprint
#define ispunct check_ispunct
#define isspace check_isspace
#define isupper check_isupper
#define isxdigit check_isxdigit
#include "b.c"
int dbg;
void FATAL(const char *fmt, ...) { va_list args; va_start(args, fmt); vfprintf(stderr,fmt,args); va_end(args); exit(2); }
int main(void)
{
    const struct charclass *cc;
    char pattern[40];
    unsigned total=0;
    setlocale(LC_ALL,"C");
    for (cc=charclasses; cc->cc_name; ++cc) {
        for (int negate=0; negate<2; ++negate) {
            unsigned before=calls;
            snprintf(pattern,sizeof(pattern), "[%s[:%s:]]", negate?"^":"",cc->cc_name);
            prestr=lastre=(const uschar *)pattern;
            if (relex() != (negate?NCCL:CCL)) return 3;
            if (calls-before != UCHAR_MAX) return 4;
            const uschar *p=rlxstr;
            for (int i=1;i<=UCHAR_MAX;i++) {
                if (cc->cc_func(i) && *p++ != i) return 5;
            }
            if (*p) return 6;
            if (relex()!=0) return 7;
            free((void *)rlxstr);
            ++total;
        }
    }
    printf("AWK_CTYPE_CLASSES_OK %u\n",total);
    return 0;
}
FIXTURE
# Real relex/quoted, adjbuf and tostring. Only unrelated CLI sections
# (including native-only I/O functions) are discarded in this host link.
cc=${CC:-cc}
flags="-O2 -ffunction-sections -fdata-sections -Wno-pointer-sign"
if [ "${AWK_CTYPE_UBSAN:-0}" = 1 ]; then
    flags="$flags -fsanitize=undefined -fno-sanitize-recover=all"
fi
"$cc" $flags -include host.h -I"$src" -I. -c "$src/run.c" -o run.o
"$cc" $flags -include host.h -I"$src" -I. -c "$src/tran.c" -o tran.o
"$cc" $flags -include host.h -I"$src" -I. -c fixture.c -o fixture.o
"$cc" $flags -Wl,--gc-sections fixture.o run.o tran.o -lm -o fixture
LC_ALL=C ./fixture
