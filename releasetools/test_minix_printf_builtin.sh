#!/bin/sh
# Host model executes the actual printf parser repeatedly, using the
# same persistent builtin entrypoint contract, not a native guest shell.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$work/host.h" <<'C'
#if defined(__linux__)
const char *getprogname(void);
#endif
C
cat > "$work/fixture.c" <<'C'
#define _GNU_SOURCE
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
int progprintf(int,char **);
#if defined(__linux__)
const char *getprogname(void){return "printf-fixture";}
#endif
static int call(char *fmt,char *value)
{
    char command[]="printf";char *argv[]={command,fmt,value,0};
#if defined(__GLIBC__)
    optind=0;
#else
    optind=1;
#if defined(__FreeBSD__) || defined(__NetBSD__) || defined(__OpenBSD__) || defined(__APPLE__)
    optreset=1;
#endif
#endif
    return progprintf(3,argv);
}
int main(void)
{
    char invalid[]="%d", n[]="ordinary", format[]="%s\\n";
    char payload[]="MINIX native archive fixture", stop[]="%b", value[]="left\\cignored";
    FILE *out=tmpfile();assert(out);
    int saved=dup(STDOUT_FILENO);assert(saved>=0);
    assert(dup2(fileno(out),STDOUT_FILENO)>=0);
    assert(call(invalid,n)==1); assert(call(format,payload)==0);
    assert(call(stop,value)==0); assert(call(format,payload)==0);
    assert(fflush(stdout)==0); assert(dup2(saved,STDOUT_FILENO)>=0);close(saved);rewind(out);
    char exact[200]={0};size_t len=fread(exact,1,sizeof(exact)-1,out);
    assert(!ferror(out));fclose(out);
    const char expected[]="0MINIX native archive fixture\nleftMINIX native archive fixture\n";
    assert(len==strlen(expected)&&!memcmp(exact,expected,len));
    puts("PASS: actual printf parser repeated numeric error/valid output/escape isolation");
    return 0;
}
C
case ${MINIX_PRINTF_SANITIZE:-0} in
 0) set --;; 1) set -- -fsanitize=undefined -fno-sanitize-recover=all;;
 2) set -- -fsanitize=address,undefined -fno-sanitize-recover=all;; *) exit 2;;
esac
"${CC:-cc}" -std=gnu99 -D_GNU_SOURCE -Dlint -DBUILTIN -Wall -Wextra -Werror \
    -Wno-unused-parameter "$@" -include "$work/host.h" \
    -c "$root/usr.bin/printf/printf.c" -o "$work/printf.o"
"${CC:-cc}" -std=gnu99 -Wall -Wextra -Werror "$@" "$work/fixture.c" "$work/printf.o" -o "$work/test"
"$work/test"
