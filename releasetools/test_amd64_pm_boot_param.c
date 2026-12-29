/* Host model of the actual PM do_svrctl and find_param operations.
 * Copies are restricted to the named local fixture buffers. No guest
 * memory, kernel operation, privilege change or hardware state is used. */
#include "pm.h"
#include <minix/callnr.h>
#include <sys/svrctl.h>
#include "native_boot_param_io.h"
#include <stdio.h>
#include <string.h>

message m_in;
int who_e=0x800e;
char monitor_params[MINIX_BOOT_PARAM_BUF_SIZE];
static struct amd64_param_scope scope;
static struct sysgetenv request;
static char answer[MINIX_BOOT_PARAM_BUF_SIZE];
static size_t copies;

int
sys_vircopy(endpoint_t src, vir_bytes src_addr, endpoint_t dst,
    vir_bytes dst_addr, phys_bytes bytes, int flags)
{
    int input=src==who_e && dst==SELF;
    if (flags || (!input && (src!=SELF || dst!=who_e)) ||
        !amd64_param_matches(&scope,who_e,input,input?src_addr:dst_addr,
            bytes,sizeof(request))) return EPERM;
    /* All addresses below belong to this isolated process's exact
     * request object, key string, answer, and actual PM stack/value. */
    memcpy((void *)dst_addr,(void *)src_addr,bytes);
    copies++;
    switch(scope.phase) {
    case AMD64_PARAM_DESCRIPTOR:
        amd64_param_descriptor_done(&scope,(vir_bytes)request.key,
            request.keylen,(vir_bytes)request.val,request.vallen,
            PMGETPARAM_KEY_MAX,MINIX_BOOT_PARAM_BUF_SIZE);
        break;
    case AMD64_PARAM_KEY:
        amd64_param_key_done(&scope);
        break;
    case AMD64_PARAM_RESULT:
        amd64_param_clear(&scope);
        break;
    default: return EINVAL;
    }
    return OK;
}

static int
check_named(char *key, size_t keylen, size_t capacity, int expected,
    size_t expected_copies, const char *value)
{
    memset(answer,0xa5,sizeof(answer));
    request=(struct sysgetenv){.key=key,.keylen=keylen,.val=answer,.vallen=capacity};
    memset(&m_in,0,sizeof(m_in));
    m_in.m_type=PM_SVRCTL;
    m_in.m_lc_svrctl.request=PMGETPARAM;
    m_in.m_lc_svrctl.arg=(vir_bytes)&request;
    amd64_param_begin(&scope,who_e,(vir_bytes)&request);
    copies=0;
    int r=do_svrctl();
    if (r!=expected || copies!=expected_copies) return 1;
    if (value) {
        size_t n=strlen(value)+1;
        if (memcmp(answer,value,n) || (unsigned char)answer[n]!=0xa5 ||
            scope.phase!=AMD64_PARAM_IDLE) return 1;
    } else if ((unsigned char)answer[0]!=0xa5) return 1;
    amd64_param_clear(&scope);
    return 0;
}

int
main(void)
{
    const char params[]="arch=amd64\0bootopt=-f\0efi_clock=202612291958.00\0";
    memcpy(monitor_params,params,sizeof(params));
    char long_key[PMGETPARAM_KEY_MAX+1];
    memset(long_key,'x',sizeof(long_key));
    long_key[sizeof(long_key)-1]=0;
    if (check_named("arch",sizeof("arch"),sizeof(answer),OK,3,"amd64") ||
        check_named("bootopt",sizeof("bootopt"),sizeof(answer),OK,3,"-f") ||
        check_named("efi_clock",sizeof("efi_clock"),sizeof(answer),OK,3,"202612291958.00") ||
        check_named("bootramdisk",sizeof("bootramdisk"),sizeof(answer),ESRCH,2,NULL) ||
        check_named("arch",sizeof("arch"),2,E2BIG,2,NULL) ||
        check_named(long_key,sizeof(long_key),sizeof(answer),EINVAL,1,NULL)) return 1;
    puts("PASS: actual PM named boot parameter lookup and bounded copy sequence (host model)");
    return 0;
}
