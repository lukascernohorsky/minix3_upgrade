/* Host-model fixture for the actual live-only adapter. No real process
 * data or filesystem is queried; only normal MIB responses are supplied. */
#include <sys/types.h>
#include <sys/sysctl.h>
#include <errno.h>
#include <kvm.h>
#include <limits.h>
#include <string.h>
#include <stdio.h>

#define CHECK(x) do { if (!(x)) return __LINE__; } while (0)
static int mock_errno, grow_once, refuse, bad_size, calls;
int *__errno(void) { return &mock_errno; }

int
sysctl(const int *mib, u_int n, void *old, size_t *len, const void *new,
    size_t newlen)
{
    ++calls;
    if (!mib || !len || new || newlen || mib[0]!=CTL_KERN) {
        errno=EINVAL;
        return -1;
    }
    if (mib[1]==KERN_PROC2 && n==6 &&
        mib[4]==(int)sizeof(struct kinfo_proc2)) {
        struct kinfo_proc2 p={0};
        p.p_pid=42;
        p.p_ppid=7;
        if (!old) {
            *len=sizeof(p)+(bad_size ? 1 : 0);
            return 0;
        }
        if (grow_once) { grow_once=0; errno=ENOMEM; return -1; }
        if (*len<sizeof(p) || mib[5]!=1) { errno=ENOMEM; return -1; }
        memcpy(old,&p,sizeof(p));
        *len=sizeof(p);
        return 0;
    }
    if (mib[1]==KERN_LWP && n==5 && mib[2]==42 &&
        mib[3]==(int)sizeof(struct kinfo_lwp)) {
        struct kinfo_lwp l={0};
        if (!old) { *len=sizeof(l); return 0; }
        if (*len<sizeof(l) || mib[4]!=1) { errno=ENOMEM; return -1; }
        memcpy(old,&l,sizeof(l));
        *len=sizeof(l);
        return 0;
    }
    if (mib[1]==KERN_PROC_ARGS && n==4 && mib[2]==42) {
        if (refuse || mib[3]==KERN_PROC_ENV || mib[3]==KERN_PROC_NENV) {
            errno=EACCES;
            return -1;
        }
        if (mib[3]==KERN_PROC_NARGV) {
            const int count=2;
            if (*len!=sizeof(count)) { errno=EINVAL; return -1; }
            memcpy(old,&count,sizeof(count));
            *len=sizeof(count);
            return 0;
        }
        if (mib[3]==KERN_PROC_ARGV) {
            const char args[]="ps\0argument";
            if (*len>sizeof(args)) *len=sizeof(args);
            memcpy(old,args,*len);
            return 0;
        }
    }
    errno=EINVAL;
    return -1;
}

int
main(void)
{
    char errbuf[_POSIX2_LINE_MAX];
    CHECK(!kvm_openfiles(NULL,"not-a-real-file",NULL,KVM_NO_FILES,errbuf) &&
        errno==ENOTSUP && calls==0);
    kvm_t *kd=kvm_openfiles(NULL,NULL,NULL,KVM_NO_FILES,errbuf);
    CHECK(kd);
    int count=-1;
    grow_once=1;
    struct kinfo_proc2 *p=kvm_getproc2(kd,KERN_PROC_PID,42,sizeof(*p),&count);
    CHECK(p && count==1 && p->p_pid==42 && p->p_ppid==7 && calls==4);
    struct kinfo_lwp *l=kvm_getlwps(kd,42,0,sizeof(*l),&count);
    CHECK(l && count==1 && p->p_ppid==7);
    char **v=kvm_getargv2(kd,p,0);
    CHECK(v && v[0] && v[1] && !v[2] &&
        !strcmp(v[0],"ps") && !strcmp(v[1],"argument"));
    v=kvm_getargv2(kd,p,5);
    CHECK(v && !strcmp(v[0],"ps") && !strcmp(v[1],"ar") && !v[2]);
    CHECK(!kvm_getenvv2(kd,p,0) && errno==EACCES && kvm_geterr(kd));
    refuse=1;
    CHECK(!kvm_getargv2(kd,p,0) && errno==EACCES);
    CHECK(!kvm_getargv2(kd,p,-1) && errno==EINVAL);
    CHECK(!kvm_getproc2(kd,KERN_PROC_PID,42,1,&count) && errno==EINVAL);
    bad_size=1;
    CHECK(!kvm_getproc2(kd,KERN_PROC_PID,42,sizeof(*p),&count) &&
        errno==EOVERFLOW && count==0 && p->p_ppid==7);
    CHECK(kvm_close(kd)==0);
    puts("PASS: live ps MIB records, retry, ppid, bounded arguments and existing denial propagation");
    return 0;
}
