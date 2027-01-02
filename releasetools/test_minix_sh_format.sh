#!/bin/sh
# Exercise the exact BSD shell formatting routine, independently of
# the parser model, with the ordinary host formatter and a failed allocation.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
awk '/^doformat\(/ {print "void";p=1;n++} p{print} p&&/^}/ {p=0;exit} END{if(n!=1)exit 1}' "$root/bin/sh/output.c" > "$work/doformat.h"
cat > "$work/test.c" <<'C'
#define _GNU_SOURCE
#include <assert.h>
#include <setjmp.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define HAVE_VASPRINTF 1
struct output {char bytes[1024];size_t used;};
static unsigned calls, fail, reported;
static jmp_buf handler;
static void outstr(const char *s,struct output *dest)
{
    size_t n=strlen(s);assert(n<sizeof(dest->bytes)-dest->used);
    memcpy(dest->bytes+dest->used,s,n+1);dest->used+=n;
}
static void out2str(const char *s)
{
    assert(!strcmp(s,"sh: could not format output\n"));reported++;
}
static void error(const char *msg,...)
{
    assert(msg==NULL);
    longjmp(handler,1);
}
static int checked_vasprintf(char **s,const char *fmt,va_list ap)
{
    calls++;
    if(fail){*s=NULL;return -1;}
    return vasprintf(s,fmt,ap);
}
#define vasprintf checked_vasprintf
#include "doformat.h"
#undef vasprintf
static void format(struct output *dest,const char *fmt,...)
{
    va_list ap;va_start(ap,fmt);doformat(dest,fmt,ap);va_end(ap);
}
int main(void)
{
    struct output out={0};char payload[]="MINIX native archive fixture";
    fail=1;
    format(&out,"literal: ");
    format(&out,"%s",payload);
    format(&out,"%s","");
    format(&out,"\n");
    assert(!calls&&!reported);
    assert(!strcmp(out.bytes,"literal: MINIX native archive fixture\n"));
    fail=0;
    format(&out,"%s %d",payload,42);
    assert(calls==1&&strstr(out.bytes,"MINIX native archive fixture 42"));
    format(&out,"%%");
    assert(calls==2&&out.bytes[out.used-1]=='%');
    fail=1;
    if(setjmp(handler)==0){format(&out,"%d",7);assert(!"failed format returned");}
    assert(calls==3&&reported==1);
    /* Failure must not corrupt a subsequent ordinary string operation. */
    format(&out,"%s"," recovered");
    assert(calls==3&&reported==1&&strstr(out.bytes,"% recovered"));
    puts("PASS: actual shell formatting literal/string no intermediate allocation; general formatting and nonrecursive failure");
}
C
case ${MINIX_SH_FORMAT_SANITIZE:-0} in
  0) set --;;
  1) set -- -fsanitize=undefined -fno-sanitize-recover=all;;
  *) exit 2;;
esac
"${CC:-cc}" -std=c17 -O1 -g -Wall -Wextra -Werror "$@" "$work/test.c" -o "$work/test"
"$work/test"
