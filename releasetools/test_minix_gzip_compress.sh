#!/bin/sh
# Actual compression and file publication functions against private fixtures.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
for name in gz_compress file_compress; do
    awk -v name="$name" '$0 ~ "^"name"\\(" {print "static off_t";p=1;n++} p {print} p&&/^}/ {p=0;exit} END {if(n!=1)exit 1}' "$root/usr.bin/gzip/gzip.c" > "$work/$name.h"
done
cat > "$work/test.c" <<'C'
#define _GNU_SOURCE
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <libgen.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>
#define BUFLEN (64*1024)
#define GZIP_MAGIC0 0x1f
#define GZIP_MAGIC1 0x8b
#define ORIG_NAME 8
#define OS_CODE 3
#define PRIdOFF PRId64
typedef struct {const char *zipped; int ziplen; const char *normal;} suffixes_t;
static suffixes_t suffixes[]={{".gz",3,""}};
static int cflag,nflag,numflag=6,fflag;
static unsigned writes, fail_write, warnings, stat_calls, fail_stat, fail_close;
static void maybe_warn(const char *msg,...){(void)msg;warnings++;}
static void maybe_warnx(const char *msg,...){(void)msg;warnings++;}
static _Noreturn void maybe_err(const char *msg,...){fprintf(stderr,"%s\n",msg);abort();}
static ssize_t fixture_write(int fd,const void *buf,size_t n){
    if (++writes==fail_write) { errno=ENOSPC; return -1; }
    return write(fd,buf,n);
}
static int fixture_fstat(int fd,struct stat *sb){
    if (++stat_calls==fail_stat) { errno=EIO; return -1; }
    return fstat(fd,sb);
}
static int fixture_close(int fd){
    int r=close(fd);
    if(fail_close && fd!=STDOUT_FILENO && ++fail_close==3){errno=EIO;return -1;}
    return r;
}
static const suffixes_t *check_suffix(char *file,int xlate){(void)file;(void)xlate;return NULL;}
static int check_outfile(const char *file){(void)file;return 1;}
static void copymodes(int fd,const struct stat *sb,const char *file){(void)fd;(void)sb;(void)file;}
static void unlink_input(const char *file,const struct stat *sb){(void)sb;assert(unlink(file)==0);}
#define write fixture_write
#include "gz_compress.h"
#undef write
#define fstat fixture_fstat
#define close fixture_close
#include "file_compress.h"
#undef fstat
#undef close
static const char data[]="ordinary compression fixture\n";
static void input(void){
    int fd=open("source",O_WRONLY|O_CREAT|O_TRUNC,0600);
    assert(fd>=0&&write(fd,data,sizeof(data)-1)==(ssize_t)(sizeof(data)-1));
    struct timespec times[2]={{123456789,0},{123456789,0}};
    assert(futimens(fd,times)==0&&close(fd)==0);
}
static void reset(void){writes=fail_write=warnings=stat_calls=fail_stat=fail_close=0;cflag=0;}
static void check_archive(const char *name){
    char buf[64];gzFile in=gzopen(name,"rb");assert(in);
    assert(gzread(in,buf,sizeof(buf))==(int)sizeof(data)-1);
    assert(!memcmp(buf,data,sizeof(data)-1));assert(gzclose(in)==Z_OK);
}
int main(void){
    char out[64];off_t compressed;
    input();reset();fail_write=1;
    assert(file_compress("source",out,sizeof(out))==-1&&warnings);
    assert(access("source",F_OK)==0&&access("source.gz",F_OK)!=0);
    reset();fail_write=2;
    assert(file_compress("source",out,sizeof(out))==-1&&warnings);
    assert(access("source",F_OK)==0&&access("source.gz",F_OK)!=0);
    reset();fail_stat=1;
    assert(file_compress("source",out,sizeof(out))==-1&&warnings);
    assert(access("source",F_OK)==0&&access("source.gz",F_OK)!=0);
    reset();fail_close=1;
    assert(file_compress("source",out,sizeof(out))==-1&&warnings);
    assert(access("source",F_OK)==0&&access("source.gz",F_OK)!=0);
    reset();
    int saved=dup(STDOUT_FILENO),fd=open("stream.gz",O_WRONLY|O_CREAT|O_TRUNC,0600);
    assert(fd>=0&&saved>=0&&dup2(fd,STDOUT_FILENO)==STDOUT_FILENO&&close(fd)==0);
    cflag=1;compressed=file_compress("source",out,sizeof(out));
    assert(compressed>0&&stat_calls==1&&!warnings&&access("source",F_OK)==0);
    assert(dup2(saved,STDOUT_FILENO)==STDOUT_FILENO&&close(saved)==0);
    check_archive("stream.gz");
    unsigned char hdr[10];fd=open("stream.gz",O_RDONLY);assert(fd>=0&&read(fd,hdr,10)==10&&close(fd)==0);
    assert(hdr[4]==0x15&&hdr[5]==0xcd&&hdr[6]==0x5b&&hdr[7]==0x07);
    reset();assert(file_compress("source",out,sizeof(out))>0&&!warnings);
    assert(access("source",F_OK)!=0);check_archive("source.gz");
    puts("PASS: actual gzip compression failure preserves input; stdout timestamp and normal archive verified");
    return 0;
}
C
case ${MINIX_GZIP_SANITIZE:-0} in
 0) set --;; 1) set -- -fsanitize=undefined -fno-sanitize-recover=all;;
 2) set -- -fsanitize=address,undefined -fno-sanitize-recover=all;; *) exit 2;;
esac
"${CC:-cc}" -std=c17 -O1 -g -Wall -Wextra -Werror "$@" "$work/test.c" -lz -o "$work/test"
(cd "$work" && ./test)
