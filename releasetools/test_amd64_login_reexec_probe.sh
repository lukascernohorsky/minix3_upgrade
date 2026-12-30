#!/bin/sh
# Real inert AF_UNIX console fixtures. No network, guest or user credentials.
set -eu
umask 077
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
${CC:-cc} -std=c17 -Wall -Wextra -Werror "$root/releasetools/amd64_transfer/login_reexec_probe.c" -o "$tmp/probe"
"$tmp/probe" --selftest
# Generate only a one-use disposable account credential in this private dir.
${CC:-cc} -std=c17 -Wall -Wextra -Werror "$root/releasetools/amd64_transfer/new_login_test_verifier.c" -lcrypt -o "$tmp/gen"
"$tmp/gen" "$tmp/password" > "$tmp/verifier"
test "$(wc -c < "$tmp/password")" -eq 32
test "$(wc -c < "$tmp/verifier")" -eq 61
if "$tmp/gen" "$tmp/password" > "$tmp/refused"; then exit 1; fi
test ! -s "$tmp/refused"
cat > "$tmp/check.c" <<'C'
#define _GNU_SOURCE
#include <crypt.h>
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
int main(int argc,char **argv) {
    assert(argc==3);
    struct stat st;assert(!stat(argv[1],&st) && (st.st_mode&0777)==0600);
    char password[33]={0},hash[62];
    FILE *p=fopen(argv[1],"rb"),*h=fopen(argv[2],"r");assert(p&&h);
    assert(fread(password,1,32,p)==32 && fgetc(p)==EOF && !fclose(p));
    assert(fgets(hash,sizeof(hash),h) && strlen(hash)==61 && !fclose(h));
    hash[60]=0;struct crypt_data data={0};
    const char *actual=crypt_r(password,hash,&data);assert(actual&&!strcmp(actual,hash));
    explicit_bzero(password,sizeof(password));
    puts("PASS: one-use private bootqa verifier matches generated fixture, not retained in logs");
}
C
${CC:-cc} -std=c17 -Wall -Wextra -Werror "$tmp/check.c" -lcrypt -o "$tmp/check"
"$tmp/check" "$tmp/password" "$tmp/verifier"
invalid() {
    if "$tmp/probe" "$tmp/no.sock" "$tmp/unused.log" "$1" "$tmp/unused-result"; then exit 1
    else test "$?" -eq 2; fi
    test ! -e "$tmp/unused.log" && test ! -e "$tmp/unused-result"
}
cp "$tmp/password" "$tmp/bad-mode"; chmod 644 "$tmp/bad-mode"; invalid "$tmp/bad-mode"
ln -s "$tmp/password" "$tmp/link"; invalid "$tmp/link"
printf '%s' test > "$tmp/short"; chmod 600 "$tmp/short"; invalid "$tmp/short"
echo 'PASS: private fixture input rejects permissive mode, symlink, short file before socket'
case "${1:-}" in "") exit 0;; --socket) ;; *) exit 2;; esac
cat > "$tmp/server.c" <<'C'
#define _POSIX_C_SOURCE 200809L
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <assert.h>
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
int main(int argc,char **argv)
{
    assert(argc==4);
    struct sockaddr_un a={.sun_family=AF_UNIX};
    assert(strlen(argv[2])<sizeof(a.sun_path));strcpy(a.sun_path,argv[2]);
    int fd=socket(AF_UNIX,SOCK_STREAM,0);assert(fd>=0);
    assert(bind(fd,(struct sockaddr *)&a,sizeof(a))==0);
    assert(listen(fd,1)==0);
    pid_t pid=fork();assert(pid>=0);
    if(!pid){execl(argv[1],argv[1],argv[2],argv[3],(char *)0);_exit(127);}
    int client=accept(fd,NULL,NULL);assert(client>=0);
    struct pollfd p={.fd=client,.events=POLLIN};
    const char decoy[]="error: login: not a prompt\n";
    assert(write(client,decoy,sizeof(decoy)-1)==(ssize_t)(sizeof(decoy)-1));
    assert(poll(&p,1,100)==0);
    assert(write(client,"Minix log",9)==9);
    assert(poll(&p,1,100)==0);
    assert(write(client,"in:",3)==3);
    assert(poll(&p,1,1000)==1);
    char got[5];size_t done=0;
    while(done<sizeof(got)){ssize_t n=read(client,got+done,sizeof(got)-done);assert(n>0);done+=(size_t)n;}
    assert(!memcmp(got,"root\r",5));
    assert(write(client,"\nlogin:",7)==7);
    assert(poll(&p,1,100)==0);
    close(client);close(fd);
    int status;assert(waitpid(pid,&status,0)==pid&&WIFEXITED(status)&&WEXITSTATUS(status)==0);
    unlink(argv[2]);
    puts("PASS: real isolated console socket receives one fixed username, no password");
    return 0;
}
C
${CC:-cc} -std=c17 -Wall -Wextra -Werror "$tmp/server.c" -o "$tmp/server"
"$tmp/server" "$tmp/probe" "$tmp/serial.sock" "$tmp/serial.log"
grep -q '^Minix login:' "$tmp/serial.log"
cat > "$tmp/auth-server.c" <<'C'
#define _POSIX_C_SOURCE 200809L
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/wait.h>
#include <assert.h>
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
static void input(int fd,char *got,size_t len) {
    struct pollfd p={.fd=fd,.events=POLLIN};
    size_t off=0;while(off<len){assert(poll(&p,1,1000)==1);
        ssize_t n=read(fd,got+off,len-off);assert(n>0);off+=(size_t)n;}
}
static void send_text(int fd,const char *s) {size_t n=strlen(s);assert(write(fd,s,n)==(ssize_t)n);}
int main(int argc,char **argv) {
    assert(argc==6);
    struct sockaddr_un a={.sun_family=AF_UNIX};
    assert(strlen(argv[2])<sizeof(a.sun_path));strcpy(a.sun_path,argv[2]);
    int fd=socket(AF_UNIX,SOCK_STREAM,0);assert(fd>=0);
    assert(!bind(fd,(struct sockaddr *)&a,sizeof(a)) && !listen(fd,1));
    pid_t pid=fork();assert(pid>=0);
    if(!pid){execl(argv[1],argv[1],argv[2],argv[3],argv[4],argv[5],(char *)0);_exit(127);}
    int c=accept(fd,NULL,NULL);assert(c>=0);struct pollfd poller={.fd=c,.events=POLLIN};
    char got[33],expected[33];FILE *f=fopen(argv[4],"rb");assert(f);
    assert(fread(expected,1,32,f)==32 && !fclose(f));expected[32]='\r';
    send_text(c,"login: ");input(c,got,7);assert(!memcmp(got,"bootqa\r",7));
    send_text(c,"\r\nnot Password:\r\nPass");assert(poll(&poller,1,100)==0);
    send_text(c,"word:");input(c,got,33);assert(!memcmp(got,expected,33));
    /* Simulate broken echo; the host must never log raw post-password data. */
    assert(write(c,expected,33)==33);memset(expected,0,sizeof(expected));memset(got,0,sizeof(got));
    send_text(c,"\r\nPassword:\r\n# \r\n");assert(poll(&poller,1,100)==0);
    send_text(c,"$ ");input(c,got,6);assert(!memcmp(got,"id -u\r",6));
    send_text(c,"id -u\r\n10010\r\n1001\r\n$ ");
    close(c);close(fd);int status;
    assert(waitpid(pid,&status,0)==pid&&WIFEXITED(status)&&WEXITSTATUS(status)==0);
    unlink(argv[2]);puts("PASS: isolated console fixture authenticates only generated bootqa path, one read-only identity command");
}
C
${CC:-cc} -std=c17 -Wall -Wextra -Werror "$tmp/auth-server.c" -o "$tmp/auth-server"
"$tmp/auth-server" "$tmp/probe" "$tmp/auth.sock" "$tmp/auth.log" "$tmp/password" "$tmp/auth-result"
grep -Fxq 'HOST: BOOTQA UID 1001 VERIFIED' "$tmp/auth-result"
if grep -Fq -f "$tmp/password" "$tmp/auth.log"; then echo 'fixture password leaked to serial log' >&2; exit 1; fi
echo 'PASS: raw echo after fixture password suppressed; separate result file required'
