#!/bin/sh
# Ordinary host fixture for the actual MINIX libc directory traversal.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
# Only the host namespace shim is synthetic; file operations are real.
printf '%s\n' '/* host libc namespace shim */' > "$work/namespace.h"
cat > "$work/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
int minix_test_getcwd(char *,size_t);
static void check(const char *expected, size_t extra)
{
    size_t size=strlen(expected)+1+extra;
    char *buf=malloc(size), after[4096];
    assert(buf!=NULL);
    memset(buf, 'x', size);
    assert(minix_test_getcwd(buf,size)==0);
    assert(strcmp(buf,expected)==0);
    assert(getcwd(after,sizeof(after)) && strcmp(after,expected)==0);
    free(buf);
}
int main(void)
{
    char cwd[4096], after[4096], shortbuf[3];
    assert(getcwd(cwd,sizeof(cwd)) && strlen(cwd)>3);
    check(cwd,0); check(cwd,4); check(cwd,4096-strlen(cwd)-1);
    errno=0;
    assert(minix_test_getcwd(shortbuf,sizeof(shortbuf))==-1 && errno==ERANGE);
    assert(getcwd(after,sizeof(after)) && strcmp(after,cwd)==0);
    errno=0;
    assert(minix_test_getcwd(shortbuf,1)==-1 && errno==EINVAL);
    assert(chdir("/")==0);
    check("/",0); check("/",8);
    assert(chdir(cwd)==0);
    puts("PASS: actual MINIX getcwd exact and overlapping buffer layouts, short buffer and cwd restoration");
    return 0;
}
C
case ${MINIX_GETCWD_SANITIZE:-0} in
    0) san=;;
    1) san='-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer';;
    2) san='-fsanitize=undefined -fno-sanitize-recover=all';;
    *) exit 2;;
esac
"${CC:-cc}" -std=c17 -D_DEFAULT_SOURCE -D__getcwd=minix_test_getcwd \
    -O1 -g -Wall -Wextra -Werror $san -I"$work" \
    "$root/minix/lib/libc/sys/__getcwd.c" "$work/test.c" -o "$work/test"
mkdir -p "$work/ordinary parent/ordinary child"
(cd "$work/ordinary parent/ordinary child" && "$work/test")
