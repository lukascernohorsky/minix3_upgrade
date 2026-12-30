#!/bin/sh
# Real inert AF_UNIX console fixture. No network, guest or credentials.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM
${CC:-cc} -std=c17 -Wall -Wextra -Werror "$root/releasetools/amd64_transfer/login_reexec_probe.c" -o "$tmp/probe"
"$tmp/probe" --selftest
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
