#!/bin/sh
# Actual pax file publication and data-copy functions with ordinary private
# fixtures; injected I/O failures test error propagation, not a guest run.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
for spec in file_subs:file_close file_subs:file_flush buf_subs:rd_wrfile buf_subs:cp_file; do
    file=${spec%:*}; name=${spec#*:}
    awk -v name="$name" '$0 ~ "^"name"\\(" {print prev;p=1;n++} p {print} p&&/^}/ {p=0;exit} {prev=$0} END{if(n!=1)exit 1}' "$root/bin/pax/$file.c" > "$work/$name.h"
done
cat > "$work/test.c" <<'C'
#define _GNU_SOURCE
#include <assert.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#define PAXPATHLEN 3072
#define MINFBSZ 512
#define BLKMULT 512
#define MIN(a,b) ((a)<(b)?(a):(b))
#define SETBITS(x) (S_ISUID|S_ISGID)
#define FILEBITS(x) 0777
typedef struct { char name[PAXPATHLEN+1]; char *org_name,*tmp_name; struct stat sb; unsigned long crc; } ARCHD;
static int pids,pmode,patime,pmtime,Mflag,docrc;
static char *xtmp_name;
static unsigned warnings,final_write,fail_close,fail_rename,fail_data,fail_read,fail_flush;
static int exit_val,blksz=32;
static char buf[32],*bufpt,*bufend;
static void syswarn(int set,int error,const char *msg,...){(void)error;(void)msg;warnings++;if(set)exit_val=1;}
static void tty_warn(int set,const char *msg,...){(void)msg;warnings++;if(set)exit_val=1;}
static int set_ids(char *name,uid_t uid,gid_t gid){(void)name;(void)uid;(void)gid;return 0;}
static void set_pmode(char *name,mode_t mode){(void)name;(void)mode;}
static mode_t apply_umask(mode_t mode){return mode;}
static void set_ftime(char *n,time_t mt,time_t at,int f,int s){(void)n;(void)mt;(void)at;(void)f;(void)s;}
static int fixture_close(int fd){int r=close(fd);if(fail_close){errno=EIO;return -1;}return r;}
static int fixture_rename(const char *a,const char *b){if(fail_rename){errno=EIO;return -1;}return rename(a,b);}
static int write_with_restart(int fd,void *b,int n){
    final_write++; if(fail_flush){return 0;} return (int)write(fd,b,(size_t)n);
}
#define close fixture_close
#define rename fixture_rename
#include "file_close.h"
#undef close
#undef rename
#include "file_flush.h"
static int xwrite(int fd,void *b,int n){if(fail_data==1){errno=ENOSPC;return -1;}if(fail_data==2)return 0;return (int)write(fd,b,(size_t)n);}
static int file_write(int fd,char *b,int n,int *rem,int *isem,int sz,char *name){
    (void)rem;(void)sz;(void)name;
    if(fail_data){syswarn(1,ENOSPC,"controlled write failure");return -1;}
    *isem=1;
    for(int i=0;i<n;i++)if(b[i]){*isem=0;break;}
    if(*isem)return lseek(fd,n,SEEK_CUR)<0?-1:n;
    return xwrite(fd,b,n);
}
static int read_with_restart(int fd,void *b,int n){if(fail_read){errno=EIO;return -1;}return (int)read(fd,b,(size_t)n);}
static int buf_fill(void){return 0;}
#include "rd_wrfile.h"
#include "cp_file.h"
static void clear(void){warnings=final_write=fail_close=fail_rename=fail_data=fail_read=fail_flush=0;exit_val=docrc=0;}
static void put(const char *path,const char *data){int fd=open(path,O_WRONLY|O_CREAT|O_TRUNC,0600);assert(fd>=0&&write(fd,data,strlen(data))==(ssize_t)strlen(data)&&close(fd)==0);}
static void same(const char *path,const char *data){char b[32];int fd=open(path,O_RDONLY);assert(fd>=0&&read(fd,b,sizeof(b))==(ssize_t)strlen(data)&&!memcmp(b,data,strlen(data))&&close(fd)==0);}
static int init(ARCHD *a){memset(a,0,sizeof(*a));strcpy(a->name,"target");a->org_name="source";a->sb.st_mode=0600;a->tmp_name=strdup("staged");assert(a->tmp_name);xtmp_name=a->tmp_name;return open(a->tmp_name,O_WRONLY|O_CREAT|O_EXCL,0600);}
static void check_close(int mode){
    ARCHD a;clear();put("target","original");
    int fd=init(&a);assert(fd>=0&&write(fd,"new",3)==3);
    fail_close=mode==2;fail_rename=mode==3;
#ifdef LEGACY_CLOSE
    file_close(&a,fd);
    assert(mode==0 || exit_val);
#else
    int r=file_close(&a,fd,mode!=1);assert(r==(mode?-1:0));
#endif
    assert(!a.tmp_name&&!xtmp_name&&access("staged",F_OK)!=0);
    same("target",mode?"original":"new");assert((exit_val!=0)==(mode!=0));
}
#ifndef LEGACY_CLOSE
static void check_extract(int mode){
    ARCHD a;clear();put("target","original");
    int fd=init(&a);assert(fd>=0);
    memset(buf,0,sizeof(buf));if(mode!=3)memcpy(buf,"new",3);
    a.sb.st_size=3;bufpt=buf;bufend=buf+(mode==2?2:3);
    fail_data=mode==1;fail_flush=mode==3;docrc=mode==4;a.crc=0;
    off_t left=123;int r=rd_wrfile(&a,fd,&left);
    if(mode==0)assert(r==0&&left==0);
    if(mode==1)assert(r==0&&left==3&&!final_write);
    if(mode==2)assert(r<0&&left==0&&!final_write);
    if(mode==3||mode==4)assert(r==1&&left==0);
    if(mode==3)assert(final_write==1);
    assert(file_close(&a,fd,r==0&&left==0)==(mode?-1:0));
    assert(!a.tmp_name&&!xtmp_name&&access("staged",F_OK)!=0);
    same("target",mode?"original":"new");assert((exit_val!=0)==(mode!=0));
}
static void check_copy(int mode){
    ARCHD a;clear();put("target","original");put("source","new");
    int fd=init(&a),src=open("source",O_RDONLY);assert(fd>=0&&src>=0&&fstat(src,&a.sb)==0);
    fail_data=mode==1?1:mode==4?2:0;fail_read=mode==2;if(mode==3)a.sb.st_size++;
    int r=cp_file(&a,src,fd);assert(r==(mode?-1:0));assert(close(src)==0);
    assert(file_close(&a,fd,r==0)==(mode?-1:0));
    assert(!a.tmp_name&&!xtmp_name&&access("staged",F_OK)!=0);
    same("target",mode?"original":"new");assert((exit_val!=0)==(mode!=0));
}
#endif
int main(void){
    for(int mode=0;mode<4;mode++)check_close(mode);
#ifndef LEGACY_CLOSE
    for(int mode=0;mode<5;mode++)check_extract(mode);
    for(int mode=0;mode<5;mode++)check_copy(mode);
    ARCHD a;clear();memset(&a,0,sizeof(a));strcpy(a.name,"target");
    put("target","original");
    int fd=open("target",O_WRONLY);assert(fd>=0);
    assert(file_close(&a,fd,0)==-1&&exit_val&&!xtmp_name);
    same("target","original");
    puts("PASS: actual pax restore preserves existing file on incomplete copy, CRC, sparse flush, close or rename failure");
#endif
    return 0;
}
C
case ${MINIX_PAX_RESTORE_SANITIZE:-0} in
 0) set --;; 1) set -- -fsanitize=undefined -fno-sanitize-recover=all;;
 2) set -- -fsanitize=address,undefined -fno-sanitize-recover=all;; *) exit 2;;
esac
legacy=
if ! grep -q '^file_close(ARCHD \*arcn, int fd, int complete)' "$work/file_close.h"; then legacy=-DLEGACY_CLOSE; fi
"${CC:-cc}" -std=c17 -O1 -g -Wall -Wextra -Werror $legacy "$@" "$work/test.c" -o "$work/test"
(cd "$work" && ./test)
