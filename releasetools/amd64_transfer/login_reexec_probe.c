/* Host-only, disposable guest console qualification. Send a fixed
 * username once; never send a password or authenticate. */
#define _POSIX_C_SOURCE 200809L
#include <sys/socket.h>
#include <sys/un.h>
#include <ctype.h>
#include <errno.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

struct prompt_scan {
    char line[128];
    size_t used;
    int overflow,sent;
};

static int login_prompt(struct prompt_scan *s,unsigned char c)
{
    if (c=='\r' || c=='\n') {
        s->used=0;
        s->overflow=0;
        return 0;
    }
    if (s->sent || s->overflow) return 0;
    if (s->used==sizeof(s->line)) {
        s->overflow=1;
        return 0;
    }
    s->line[s->used++]=(char)c;
    if (s->used<6 || memcmp(s->line+s->used-6,"login:",6)) return 0;
    size_t n=s->used-6;
    if (!n) return 1;
    if (s->line[n-1]!=' ') return 0;
    for (size_t j=0;j+1<n;++j)
        if (!isalnum((unsigned char)s->line[j]) && s->line[j]!='.' &&
            s->line[j]!='_' && s->line[j]!='-') return 0;
    return n>1;
}

static int write_all(int fd,const char *p,size_t n)
{
    while (n) {
        ssize_t k=write(fd,p,n);
        if(k<0 && errno==EINTR) continue;
        if(k<=0) return -1;
        p+=k;
        n-=(size_t)k;
    }
    return 0;
}

static int selftest(void)
{
    const char *tests[]={"login:","minix login:","error: login:",
        "diagnostic mentions login:","x login:\nlogin:","bad! login:"};
    const int expected[]={1,1,0,0,1,0};
    for(size_t i=0;i<sizeof(tests)/sizeof(tests[0]);++i) {
        struct prompt_scan s={0};
        unsigned n=0;
        for(const unsigned char *p=(const unsigned char *)tests[i];*p;++p)
            if(login_prompt(&s,*p)) {++n;s.sent=1;}
        if(n!=(unsigned)expected[i]) return 1;
    }
    puts("PASS: fixed guest login prompt scanner, at most one username");
    return 0;
}

int main(int argc,char **argv)
{
    if(argc==2 && !strcmp(argv[1],"--selftest")) return selftest();
    if(argc!=3) return 2;
    struct sockaddr_un a={.sun_family=AF_UNIX};
    if(strlen(argv[1])>=sizeof(a.sun_path)) return 2;
    strcpy(a.sun_path,argv[1]);
    signal(SIGPIPE,SIG_IGN);
    FILE *log=fopen(argv[2],"ab");
    if(!log) return 1;
    int fd=-1;
    const struct timespec delay={0,100000000};
    for(unsigned attempt=0;attempt<100;++attempt) {
        fd=socket(AF_UNIX,SOCK_STREAM,0);
        if(fd<0) break;
        if(connect(fd,(struct sockaddr *)&a,sizeof(a))==0) break;
        close(fd);
        fd=-1;
        nanosleep(&delay,NULL);
    }
    if(fd<0){fclose(log);return 1;}
    struct prompt_scan scan={0};
    struct pollfd p={.fd=fd,.events=POLLIN};
    time_t start=time(NULL);
    char buf[4096];
    int ok=0;
    while(time(NULL)-start<310) {
        int r=poll(&p,1,1000);
        if(r<0 && errno==EINTR) continue;
        if(r<0) break;
        if(!r) continue;
        ssize_t n=read(fd,buf,sizeof(buf));
        if(n<0 && errno==EINTR) continue;
        if(n<=0) {ok=scan.sent;break;}
        if(fwrite(buf,1,(size_t)n,log)!=(size_t)n || fflush(log)) break;
        for(ssize_t i=0;i<n;++i) {
            if(!login_prompt(&scan,(unsigned char)buf[i])) continue;
            if(write_all(fd,"root\r",5)<0) goto done;
            scan.sent=1;
        }
    }
done:
    close(fd);
    if(fclose(log)) return 1;
    return ok?0:1;
}
