#!/bin/sh
# Execute the actual SHELL builtin, imported getopt and complete output.c
# using a host-only allocator/interrupt diagnostic adapter and local files.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM
cat > "$work/compat.h" <<'C'
#include <sys/ioctl.h>
#undef CEOF
const char *getprogname(void);
C
rename='-Dgetopt=qa_getopt -Doptind=qa_optind -Doptreset=qa_optreset -Dopterr=qa_opterr -Doptopt=qa_optopt -Doptarg=qa_optarg'
cc=${CC:-cc}
case ${MINIX_SH_OUTPUT_SANITIZE:-0} in
 0) set --;; 1) set -- -fsanitize=undefined -fno-sanitize-recover=all;;
 2) set -- -fsanitize=address,undefined -fno-sanitize-recover=all;; *) exit 2;;
esac
"$cc" -std=gnu99 -D_GNU_SOURCE -Dlint -DSHELL -D__minix -D__SVR4 \
 '-D__printflike(a,b)=' '-D__dead=__attribute__((noreturn))' \
 -Wall -Wextra -Werror -Wno-unused-value -Wno-unused-parameter "$@" $rename \
 -include "$work/compat.h" -I"$root/bin/sh" -c "$root/usr.bin/printf/printf.c" -o "$work/printf.o"
"$cc" -std=gnu99 -D_GNU_SOURCE -Dlint -DSHELL -D__minix -D__SVR4 \
 '-D__printflike(a,b)=' '-D__dead=__attribute__((noreturn))' \
 -Wall -Wextra -Werror -Wno-unused-value -Wno-unused-parameter "$@" \
 -include "$work/compat.h" -I"$root/bin/sh" -c "$root/bin/sh/output.c" -o "$work/output.o"
"$cc" -std=gnu99 -D_GNU_SOURCE -D_NAMESPACE_H_ '-D__RCSID(x)=' \
 '-D__UNCONST(a)=((void *)(a))' -D_DIAGASSERT=assert $rename \
 -Wall -Wextra -Werror "$@" -include "$work/compat.h" -I"$root/lib/libc/include" \
 -c "$root/lib/libc/stdlib/getopt.c" -o "$work/getopt.o"
cat > "$work/harness.c" <<'C'
#include <assert.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
#define __printflike(a,b)
#include "output.h"
int printfcmd(int,char **);
extern int qa_optind,qa_optreset;
volatile int suppressint,intpending;
const char *commandname="printf-fixture";
const char *getprogname(void){return commandname;}
void *ckmalloc(size_t n){void *p=malloc(n);assert(p);return p;}
void *ckrealloc(void *old,int n){assert(n>0);void *p=realloc(old,(size_t)n);assert(p);return p;}
void error(const char *fmt,...){(void)fmt;abort();}
void onint(void){abort();}
void sh_warn(const char *fmt,...){(void)fmt;}
void sh_warnx(const char *fmt,...){(void)fmt;}
static int invoke(int fd,const char *format,const char *value){
    char cmd[]="printf",fmt[32],arg[64];
    assert(strlen(format)<sizeof fmt);strcpy(fmt,format);
    if(value){assert(strlen(value)<sizeof arg);strcpy(arg,value);}
    char *av[]={cmd,fmt,value?arg:NULL,NULL};
    assert(!output.buf);output.fd=fd;out1=&output;out2=&errout;
    qa_optreset=1;qa_optind=1;
    int r=finish_builtin_output(printfcmd(value?3:2,av));
    freestdout();return r;
}
static void check(int fd,const char *s){
    char b[128];size_t n=strlen(s);assert(lseek(fd,0,SEEK_SET)==0);
    assert(read(fd,b,sizeof b)==(ssize_t)n&&!memcmp(b,s,n));
}
int main(int argc,char **argv){
    const char *value="MINIX native archive fixture",*line="MINIX native archive fixture\n";
    assert(argc==3);
    int fd=open(argv[1],O_CREAT|O_EXCL|O_RDWR,0600);assert(fd>=0);
    assert(invoke(fd,"%s\\n",value)==0);check(fd,line);
    assert(ftruncate(fd,0)==0&&lseek(fd,0,SEEK_SET)==0);
    assert(invoke(fd,"literal\\n",NULL)==0);check(fd,"literal\n");assert(close(fd)==0);
    fd=open(argv[1],O_RDONLY);assert(fd>=0);
    assert(invoke(fd,"%s\\n",value)!=0);assert(close(fd)==0);
    fd=open(argv[1],O_RDWR|O_TRUNC);assert(fd>=0);
    assert(invoke(fd,"%s\\n",value)==0);check(fd,line);assert(close(fd)==0);
    pid_t pid=fork();assert(pid>=0);
    if(pid==0){fd=open(argv[2],O_CREAT|O_EXCL|O_RDWR,0600);if(fd<0||invoke(fd,"%s\\n",value)!=0||close(fd)!=0)_exit(1);_exit(0);}
    int status;assert(waitpid(pid,&status,0)==pid&&WIFEXITED(status)&&WEXITSTATUS(status)==0);
    fd=open(argv[2],O_RDONLY);assert(fd>=0);check(fd,line);assert(close(fd)==0);
    puts("PASS: actual SHELL printf + getopt + output, parent/child actual bytes and read-only FD refusal");return 0;
}
C
"$cc" -std=gnu99 -Wall -Wextra -Werror "$@" -I"$root/bin/sh" "$work/harness.c" "$work/printf.o" "$work/output.o" "$work/getopt.o" -o "$work/test"
"$work/test" "$work/payload" "$work/child"
