/* SPDX-License-Identifier: BSD-2-Clause
 *
 * A live-only KVM_NO_FILES backend for the native MINIX ps qualification.
 * The ordinary MIB server remains the authority for process data. This
 * backend provides no kernel file, memory image or raw read interface.
 */
#include <sys/types.h>
#include <sys/sysctl.h>
#include <errno.h>
#include <kvm.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define PS_MIB_MAX (16U*1024U*1024U)
struct __kvm {
    void *procs, *lwps;
    char *args;
    char **vector;
    char error[_POSIX2_LINE_MAX];
};

static void
record_error(kvm_t *kd, const char *what)
{
    const int saved=errno;
    if (kd) (void)snprintf(kd->error,sizeof(kd->error),"%s: %s",what,
        strerror(saved));
    errno=saved;
}

kvm_t *
kvm_openfiles(const char *uf, const char *mf, const char *sf, int flags,
    char *errbuf)
{
    if (uf || mf || sf || flags!=KVM_NO_FILES) {
        errno=ENOTSUP;
        if (errbuf) (void)snprintf(errbuf,_POSIX2_LINE_MAX,
            "only live sysctl process queries are supported");
        return NULL;
    }
    kvm_t *kd=calloc(1,sizeof(*kd));
    if (!kd && errbuf)
        (void)snprintf(errbuf,_POSIX2_LINE_MAX,"%s",strerror(errno));
    return kd;
}

int
kvm_close(kvm_t *kd)
{
    if (!kd) return 0;
    free(kd->procs);
    free(kd->lwps);
    free(kd->vector);
    free(kd->args);
    free(kd);
    return 0;
}

char *
kvm_geterr(kvm_t *kd)
{
    return kd ? kd->error : NULL;
}

/* Preserve the count/record-size contract, without racing an extending
 * process list indefinitely or retaining a partially copied result. */
static void *
records(kvm_t *kd, int *mib, unsigned n, size_t esize, size_t expected,
    int *cnt, void **buffer, const char *what)
{
    if (!kd || !cnt || esize!=expected || !esize || esize>INT_MAX) {
        errno=EINVAL;
        record_error(kd,what);
        return NULL;
    }
    *cnt=0;
    for (unsigned attempt=0;attempt<4;++attempt) {
        size_t bytes=0;
        mib[n-1]=0;
        if (sysctl(mib,n,NULL,&bytes,NULL,0)<0) break;
        if (bytes>PS_MIB_MAX || bytes%esize || bytes/esize>INT_MAX) {
            errno=EOVERFLOW;
            break;
        }
        void *next=malloc(bytes ? bytes : esize);
        if (!next) break;
        const size_t capacity=bytes;
        mib[n-1]=(int)(bytes/esize);
        if (sysctl(mib,n,next,&bytes,NULL,0)==0) {
            if (bytes>capacity || bytes%esize) {
                free(next);
                errno=EIO;
                break;
            }
            free(*buffer);
            *buffer=next;
            *cnt=(int)(bytes/esize);
            return next;
        }
        const int error=errno;
        free(next);
        errno=error;
        if (errno!=ENOMEM) break;
    }
    record_error(kd,what);
    return NULL;
}

struct kinfo_proc2 *
kvm_getproc2(kvm_t *kd, int op, int arg, size_t esize, int *cnt)
{
    int mib[]={CTL_KERN,KERN_PROC2,op,arg,(int)sizeof(struct kinfo_proc2),0};
    return records(kd,mib,6,esize,sizeof(struct kinfo_proc2),cnt,
        kd ? &kd->procs : NULL,"kvm_getproc2");
}

struct kinfo_lwp *
kvm_getlwps(kvm_t *kd, int pid, u_long paddr, size_t esize, int *cnt)
{
    /* paddr is only relevant to kernel-dump backends. */
    (void)paddr;
    int mib[]={CTL_KERN,KERN_LWP,pid,(int)sizeof(struct kinfo_lwp),0};
    return records(kd,mib,5,esize,sizeof(struct kinfo_lwp),cnt,
        kd ? &kd->lwps : NULL,"kvm_getlwps");
}

static char **
strings(kvm_t *kd,const struct kinfo_proc2 *kp,int nchr,int type)
{
    if (!kd || !kp || nchr<0 || nchr>ARG_MAX) {
        errno=EINVAL;
        record_error(kd,"process strings");
        return NULL;
    }
    const size_t limit=nchr ? (size_t)nchr : (size_t)ARG_MAX;
    int count=0;
    size_t bytes=sizeof(count);
    int mib[]={CTL_KERN,KERN_PROC_ARGS,kp->p_pid,
        type==KERN_PROC_ARGV ? KERN_PROC_NARGV : KERN_PROC_NENV};
    if (sysctl(mib,4,&count,&bytes,NULL,0)<0) goto failed;
    if (bytes!=sizeof(count) || count<0 || count>ARG_MAX) {
        errno=EIO;
        goto failed;
    }
    char *data=calloc(limit+1,1);
    char **vec=calloc((size_t)count+1,sizeof(*vec));
    if (!data || !vec) {
        free(data);
        free(vec);
        goto failed;
    }
    mib[3]=type;
    bytes=limit;
    if (sysctl(mib,4,data,&bytes,NULL,0)<0 || bytes>limit) {
        const int error=bytes>limit ? EIO : errno;
        free(data);
        free(vec);
        errno=error;
        goto failed;
    }
    /* The trailing extra byte is always owned, even when the MIB
     * truncates the last display string to the requested width. */
    data[bytes]='\0';
    size_t off=0, used=0;
    while (off<bytes && used<(size_t)count) {
        vec[used++]=data+off;
        const char *end=memchr(data+off,'\0',bytes-off);
        if (!end) break;
        off=(size_t)(end-data)+1;
    }
    vec[used]=NULL;
    free(kd->vector);
    free(kd->args);
    kd->vector=vec;
    kd->args=data;
    return vec;
failed:
    record_error(kd,"process strings");
    return NULL;
}

char **
kvm_getargv2(kvm_t *kd,const struct kinfo_proc2 *kp,int nchr)
{
    return strings(kd,kp,nchr,KERN_PROC_ARGV);
}

char **
kvm_getenvv2(kvm_t *kd,const struct kinfo_proc2 *kp,int nchr)
{
    return strings(kd,kp,nchr,KERN_PROC_ENV);
}
