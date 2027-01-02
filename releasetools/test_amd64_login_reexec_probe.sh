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
case "${1:-}" in "") exit 0;; --socket|--pipe) ;; *) exit 2;; esac
if [ "$1" = --socket ]; then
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
fi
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
    int fail_archive=!strcmp(argv[2],"--archive-fail");
    int fail_mmap=!strcmp(argv[2],"--installer-fail");
    int missing_mmap=!strcmp(argv[2],"--installer-missing");
    int installer=fail_mmap||missing_mmap||!strcmp(argv[2],"--installer-stdio");
    int archive=fail_archive||!strcmp(argv[2],"--archive-stdio")||installer;
    int piped=archive||!strcmp(argv[2],"--stdio"),fd=-1,in[2],out[2];
    if(piped) {assert(!pipe(in)&&!pipe(out));}
    else {
        struct sockaddr_un a={.sun_family=AF_UNIX};
        assert(strlen(argv[2])<sizeof(a.sun_path));strcpy(a.sun_path,argv[2]);
        fd=socket(AF_UNIX,SOCK_STREAM,0);assert(fd>=0);
        assert(!bind(fd,(struct sockaddr *)&a,sizeof(a)) && !listen(fd,1));
    }
    pid_t pid=fork();assert(pid>=0);
    if(!pid){
        if(piped){assert(dup2(in[0],STDIN_FILENO)>=0&&dup2(out[1],STDOUT_FILENO)>=0);
            close(in[0]);close(in[1]);close(out[0]);close(out[1]);}
        execl(argv[1],argv[1],fail_archive?"--archive-stdio":installer?"--installer-stdio":argv[2],argv[3],argv[4],argv[5],(char *)0);_exit(127);}
    int c,w;
    if(piped){close(in[0]);close(out[1]);c=out[0];w=in[1];}
    else {c=accept(fd,NULL,NULL);assert(c>=0);w=c;}
    struct pollfd poller={.fd=c,.events=POLLIN};
    char got[33],expected[33];FILE *f=fopen(argv[4],"rb");assert(f);
    assert(fread(expected,1,32,f)==32 && !fclose(f));expected[32]='\r';
    send_text(w,"login: ");input(c,got,7);assert(!memcmp(got,"bootqa\r",7));
    send_text(w,"\r\nnot Password:\r\nPass");assert(poll(&poller,1,100)==0);
    send_text(w,"word:");input(c,got,33);assert(!memcmp(got,expected,33));
    /* Simulate broken echo; the host must never log raw post-password data. */
    assert(write(w,expected,33)==33);memset(expected,0,sizeof(expected));memset(got,0,sizeof(got));
    send_text(w,"\r\nPassword:\r\n# \r\n");assert(poll(&poller,1,100)==0);
    send_text(w,"$ ");
    if(piped) {
        const char cmd[]="id -u; uname -m; f=\"$HOME/.bios-qa-$$\"; (umask 077; set -C; echo BIOS_RAM_FILE_OK > \"$f\") && cat \"$f\" && rm \"$f\" && test ! -e \"$f\" && test \"$(wc -c < /var/run/utmpx)\" -ge 1560 && echo BIOS_RAM_CLEANUP_OK\r";
        char actual[sizeof(cmd)-1];input(c,actual,sizeof(actual));assert(!memcmp(actual,cmd,sizeof(actual)));
        send_text(w,"10010\r\n1001\r\ni386\r\nBIOS_RAM_FILE_OK\r\n");
        assert(access(argv[5],F_OK)!=0);
        send_text(w,"amd64\r\nBIOS_RAM_FILE_OK\r\nBIOS_RAM_CLEANUP_OK\r\n");
        if(archive) {
            send_text(w,"echo ARCHIVEQA_OK\r\n");
            assert(poll(&poller,1,100)==0 && access(argv[5],F_OK)!=0);
            send_text(w,"$ ");
            static const char command[]="sh /archiveqa/run.sh\r";
            char rest[sizeof(command)-1];input(c,rest,sizeof(rest));assert(!memcmp(rest,command,sizeof(rest)));
            if(installer) {
                send_text(w,"ARCHIVEQA_OK\r\nARCHIVEQA_START\r\nARCHIVEQA_HOME_OK\r\nARCHIVEQA_EXEC_OK\r\n");
                assert(access(argv[5],F_OK)!=0);
                if(fail_mmap) {
                    send_text(w,"ARCHIVEQA_FILE_MMAP_FAILED_SHARED\r\nARCHIVEQA_FILE_MMAP_STAGE_SHARED_CALL\r\nARCHIVEQA_FILE_MMAP_ERRNO_86\r\nARCHIVEQA_FILE_MMAP_EXIT_1\r\nARCHIVEQA_FILE_MMAP_OK\r\nARCHIVEQA_INSTALL_MFS_OK\r\nARCHIVEQA_CAUSE_INSTALL_FILE_MMAP\r\nARCHIVEQA_OK\r\nARCHIVEQA_FAILED\r\n");
                } else if(missing_mmap) {
                    send_text(w,"ARCHIVEQA_INSTALL_MFS_OK\r\nARCHIVEQA_OK\r\n");
                } else {
                    send_text(w,"ARCHIVEQA_FILE_MMAP_OK\r\nARCHIVEQA_INSTALL_MFS_OK\r\nARCHIVEQA_OK\r\n");
                }
            } else {
            send_text(w,"ARCHIVEQA_OK\r\nARCHIVEQA_START\r\nARCHIVEQA_HOME_OK\r\nARCHIVEQA_PAYLOAD_OK\r\nARCHIVEQA_TAR_OK\r\nARCHIVEQA_GZIP_OK\r\nARCHIVEQA_RNG_NODE_ABSENT\r\nARCHIVEQA_DECODE_START\r\nARCHIVEQA_DECODE_SIZE_OK\r\nARCHIVEQA_LIST_START\r\nARCHIVEQA_LIST_OK\r\nARCHIVEQA_RESTORE_START\r\nARCHIVEQA_PLAIN_OK\r\nARCHIVEQA_PAX_Z_OK\r\nARCHIVEQA_COMPARE_OK\r\n");
            assert(access(argv[5],F_OK)!=0);
            send_text(w,fail_archive?"ARCHIVEQA_OK\r\nARCHIVEQA_CAUSE_arbitrary\r\nARCHIVEQA_CAUSE_PRINTF_SIZE\r\nARCHIVEQA_OK\r\nARCHIVEQA_FAILED\r\n":"ARCHIVEQA_PRINTF_OK\r\nARCHIVEQA_EXEC_OK\r\nARCHIVEQA_OK\r\n");
            }
        }
    } else {
        input(c,got,6);assert(!memcmp(got,"id -u\r",6));
        send_text(w,"id -u\r\n10010\r\n1001\r\n$ ");
    }
    close(c);if(w!=c) close(w);if(fd>=0)close(fd);int status;
    assert(waitpid(pid,&status,0)==pid&&WIFEXITED(status)&&WEXITSTATUS(status)==((fail_archive||fail_mmap||missing_mmap)?1:0));
    if(fail_archive||fail_mmap||missing_mmap)assert(access(argv[5],F_OK)!=0);
    if(!piped)unlink(argv[2]);
    puts("PASS: isolated console fixture authenticates only generated bootqa path and checks ordered results");
}
C
${CC:-cc} -std=c17 -Wall -Wextra -Werror "$tmp/auth-server.c" -o "$tmp/auth-server"
if [ "$1" = --socket ]; then
    "$tmp/auth-server" "$tmp/probe" "$tmp/auth.sock" "$tmp/auth.log" "$tmp/password" "$tmp/auth-result"
else
    "$tmp/auth-server" "$tmp/probe" --stdio "$tmp/auth.log" "$tmp/password" "$tmp/auth-result"
    grep -Fxq 'HOST: BOOTQA AMD64 AND RAM FILE VERIFIED' "$tmp/auth-result"
    "$tmp/auth-server" "$tmp/probe" --archive-stdio "$tmp/archive.log" "$tmp/password" "$tmp/archive-result"
    grep -Fxq 'HOST: BOOTQA UID 1001 VERIFIED' "$tmp/archive-result"
    grep -Fxq 'HOST: BOOTQA AMD64 AND RAM FILE VERIFIED' "$tmp/archive-result"
    grep -Fxq 'HOST: BOOTQA NATIVE ARCHIVE FIXTURE VERIFIED' "$tmp/archive-result"
    if grep -Fxq 'HOST: BOOTQA NATIVE INSTALLER MFS FIXTURE VERIFIED' "$tmp/archive-result"; then exit 1; fi
    "$tmp/auth-server" "$tmp/probe" --installer-stdio "$tmp/installer.log" "$tmp/password" "$tmp/installer-result"
    grep -Fxq 'HOST: BOOTQA NATIVE INSTALLER MFS FIXTURE VERIFIED' "$tmp/installer-result"
    if grep -Fxq 'HOST: BOOTQA NATIVE ARCHIVE FIXTURE VERIFIED' "$tmp/installer-result"; then exit 1; fi
    grep -Fxq 'HOST: ARCHIVEQA_EXEC_OK' "$tmp/archive.log"
    grep -Fxq 'HOST: ARCHIVEQA_INSTALL_MFS_OK' "$tmp/installer.log"
    grep -Fxq 'HOST: ARCHIVEQA_FILE_MMAP_OK' "$tmp/installer.log"
    "$tmp/auth-server" "$tmp/probe" --installer-fail "$tmp/installer-fail.log" "$tmp/password" "$tmp/installer-fail-result"
    test ! -e "$tmp/installer-fail-result"
    grep -Fxq 'HOST: ARCHIVEQA_FILE_MMAP_FAILED_SHARED' "$tmp/installer-fail.log"
    grep -Fxq 'HOST: ARCHIVEQA_FILE_MMAP_STAGE_SHARED_CALL' "$tmp/installer-fail.log"
    grep -Fxq 'HOST: ARCHIVEQA_FILE_MMAP_ERRNO_86' "$tmp/installer-fail.log"
    grep -Fxq 'HOST: ARCHIVEQA_FILE_MMAP_EXIT_1' "$tmp/installer-fail.log"
    grep -Fxq 'HOST: ARCHIVEQA_INSTALL_MFS_OK (mmap failed; installer not qualified)' "$tmp/installer-fail.log"
    grep -Fxq 'HOST: ARCHIVEQA_CAUSE_INSTALL_FILE_MMAP' "$tmp/installer-fail.log"
    "$tmp/auth-server" "$tmp/probe" --installer-missing "$tmp/installer-missing.log" "$tmp/password" "$tmp/installer-missing-result"
    test ! -e "$tmp/installer-missing-result"
    if grep -Fq 'HOST: BOOTQA NATIVE INSTALLER MFS FIXTURE VERIFIED' "$tmp/installer-missing.log"; then exit 1; fi
    grep -Fxq 'HOST: ARCHIVEQA_RNG_NODE_ABSENT' "$tmp/archive.log"
    if grep -Fxq 'HOST: ARCHIVEQA_RNG_NODE_PRESENT' "$tmp/archive.log"; then exit 1; fi
    if grep -Fq -f "$tmp/password" "$tmp/archive.log"; then exit 1; fi
    "$tmp/auth-server" "$tmp/probe" --archive-fail "$tmp/archive-fail.log" "$tmp/password" "$tmp/archive-fail-result"
    test ! -e "$tmp/archive-fail-result"
    grep -Fxq 'HOST: ARCHIVE FIXTURE FAILED BEFORE COMPLETION' "$tmp/archive-fail.log"
    grep -Fxq 'HOST: ARCHIVEQA_CAUSE_PRINTF_SIZE' "$tmp/archive-fail.log"
    if grep -Fq 'ARCHIVEQA_CAUSE_arbitrary' "$tmp/archive-fail.log"; then exit 1; fi
    if grep -Fq -f "$tmp/password" "$tmp/archive-fail.log"; then exit 1; fi
fi
grep -Fxq 'HOST: BOOTQA UID 1001 VERIFIED' "$tmp/auth-result"
if grep -Fq -f "$tmp/password" "$tmp/auth.log"; then echo 'fixture password leaked to serial log' >&2; exit 1; fi
echo 'PASS: raw echo after fixture password suppressed; separate result file required'
