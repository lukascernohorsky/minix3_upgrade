#!/bin/sh
# Actual cat raw output loop with controlled ordinary write results.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
awk '/^raw_cat\(int rfd\)/ {print "void";p=1;n++} p {print} p&&/^}/ {p=0;exit} END {if(n!=1)exit 1}' "$root/bin/cat/cat.c" > "$work/raw.h"
cat > "$work/test.c" <<'C'
#define _POSIX_C_SOURCE 200809L
#include <assert.h>
#include <errno.h>
#include <setjmp.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
static size_t bsize;
static int rval;
static const char *filename="fixture";
static unsigned mode,reads,writes;
static size_t copied;
static jmp_buf failed;
static int error_code;
static const char input[]="ordinary";
static int mock_fileno(FILE *stream){assert(stream==stdout);return 1;}
static int mock_fstat(int fd,struct stat *sb){assert(fd==1);sb->st_blksize=4096;return 0;}
static ssize_t mock_read(int fd,void *buf,size_t n){assert(fd==3&&n>=8);if(reads++)return 0;memcpy(buf,input,8);return 8;}
static ssize_t mock_write(int fd,const void *buf,size_t n){
    assert(fd==1&&n&&n<=8&&copied+n==8&&!memcmp(buf,input+copied,n));writes++;
    if(mode==1&&writes==1)return 0;
    if(mode==2){errno=ENOSPC;return -1;}
    size_t take=(mode==3&&writes==1)?3:n;copied+=take;return (ssize_t)take;
}
static _Noreturn void mock_err(int status,const char *msg,...){assert(status==EXIT_FAILURE&&!strcmp(msg,"stdout"));error_code=errno;longjmp(failed,1);}
static void mock_warn(const char *msg,...){(void)msg;assert(0);}
static void mock_warnx(const char *msg,...){(void)msg;assert(0);}
#define fileno mock_fileno
#define fstat mock_fstat
#define read mock_read
#define write mock_write
#define err mock_err
#define warn mock_warn
#define warnx mock_warnx
#include "raw.h"
static void run(unsigned m,int want){
    mode=m;reads=writes=0;copied=0;error_code=0;
    if(!setjmp(failed)){raw_cat(3);assert(!want&&copied==8&&reads==2);}
    else{assert(want&&error_code==want&&writes==1&&copied==0);}
    assert(!rval);
}
int main(void){run(1,EIO);run(2,ENOSPC);run(3,0);assert(writes==2);run(0,0);assert(writes==1);puts("PASS: actual cat raw output zero-progress error and ordinary partial write completion");return 0;}
C
case ${MINIX_CAT_SANITIZE:-0} in
 0) set --;; 1) set -- -fsanitize=undefined -fno-sanitize-recover=all;;
 2) set -- -fsanitize=address,undefined -fno-sanitize-recover=all;; *) exit 2;;
esac
"${CC:-cc}" -std=c17 -O1 -g -Wall -Wextra -Werror "$@" "$work/test.c" -o "$work/test"
"$work/test"
