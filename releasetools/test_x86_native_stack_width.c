#define _MINIX_SYSTEM
#include <lib.h>
#include <sys/exec.h>
#include <sys/exec_elf.h>
#include <stdint.h>
#include <string.h>

#define CHECK(x) do { if (!(x)) return __LINE__; } while (0)
static _Alignas(16) char frame[4096];
vir_bytes minix_get_user_sp(void);
vir_bytes
minix_get_user_sp(void)
{
#if defined(__x86_64__)
    return UINT64_C(0x00007fffabcde000);
#else
    return UINT32_C(0xf0000000);
#endif
}
static int
one_case(char *const *argv, char *const *envp, int ac, int ec)
{
    size_t size=0;
    int argc=0, envc=0;
    char overflow=0;
    minix_stack_ptr_t vsp=0;
    struct ps_strings *ps=NULL;
    minix_stack_params("fixture",argv,envp,&size,&overflow,&argc,&envc);
    CHECK(!overflow && argc==ac && envc==ec && size<sizeof(frame));
    memset(frame,0x5a,sizeof(frame));
    minix_stack_fill("fixture",argc,argv,envc,envp,size,frame,&vsp,&ps);
    vir_bytes base=(vir_bytes)vsp;
    CHECK(base==minix_get_user_sp()-size);
#if defined(__x86_64__)
    CHECK(base>UINT32_MAX && !(base&15));
#else
    CHECK(!(base&3));
#endif
    CHECK(ps && (char *)ps>=frame &&
        (char *)ps+sizeof(*ps)<=frame+size);
    CHECK((uintptr_t)ps->ps_argvstr==base+sizeof(void *));
    CHECK((uintptr_t)ps->ps_envstr==base+((size_t)argc+2)*sizeof(void *));
    CHECK(ps->ps_nargvstr==argc && ps->ps_nenvstr==envc);
    char **words=(char **)frame;
    CHECK((uintptr_t)words[0]==(unsigned)argc);
    CHECK(!words[argc+1] && !words[argc+envc+2]);
    size_t offset=((size_t)argc+(size_t)envc+3)*sizeof(void *);
    size_t end=offset+PMEF_AUXVECTORS*sizeof(AuxInfo)+PMEF_EXECNAMELEN1;
    CHECK(end<size);
    for (size_t i=offset;i<end;++i) CHECK(frame[i]==0);
    for (int i=0;i<argc;++i) {
        vir_bytes addr=(vir_bytes)words[i+1];
        CHECK(addr>=base && addr-base>=end && addr-base<size);
        CHECK(!strcmp(frame+(addr-base),argv[i]));
    }
    for (int i=0;i<envc;++i) {
        vir_bytes addr=(vir_bytes)words[argc+2+i];
        CHECK(addr>=base && addr-base>=end && addr-base<size);
        CHECK(!strcmp(frame+(addr-base),envp[i]));
    }
    CHECK(frame[size]==0x5a);
    return 0;
}
int main(void);
int main(void)
{
    char *argv[]={"fixture","one","two words",NULL};
    char *env[]={"A=b","C=three",NULL};
    char *empty[]={NULL};
    int r=one_case(argv,env,3,2);
    if (r) return r;
    r=one_case(argv,empty,3,0);
    if (r) return r;
    r=one_case(empty,empty,0,0);
    if (r) return r;
#if defined(__x86_64__)
    const vir_bytes top=UINT64_C(0x700012340000);
    minix_stack_ptr_t sp=17;
    vir_bytes ps=19;
    size_t size=23;
    memset(frame,0x5a,sizeof frame);
    CHECK(minix_stack_build_at(argv,env,top-4096,top,frame,16,&sp,&size,&ps)==E2BIG);
    CHECK(sp==17 && size==23 && ps==19 && frame[0]==0x5a);
    CHECK(minix_stack_build_at(empty,env,top-4096,top,frame,sizeof frame,&sp,&size,&ps)==EINVAL);
    CHECK(minix_stack_build_at(argv,env,top-4096,top+1,frame,sizeof frame,&sp,&size,&ps)==EINVAL);
    CHECK(minix_stack_build_at(argv,env,top-4096,UINT64_C(0x800000000010),frame,sizeof frame,&sp,&size,&ps)==EINVAL);
    CHECK(minix_stack_build_at(argv,env,top-16,top,frame,sizeof frame,&sp,&size,&ps)==E2BIG);
    CHECK(sp==17 && size==23 && ps==19 && frame[0]==0x5a);
    CHECK(minix_stack_build_at(argv,NULL,top-4096,top,frame,sizeof frame,&sp,&size,&ps)==0);
    CHECK(sp==top-size && !(sp&15) && ps>=sp && ps+sizeof(struct ps_strings)<=top);
    CHECK(((uintptr_t *)frame)[0]==3 && ((uintptr_t *)frame)[4]==0 && ((uintptr_t *)frame)[5]==0);
    const size_t exact=size;
    CHECK(minix_stack_build_at(argv,NULL,top-exact,top,frame,exact,&sp,&size,&ps)==0 && size==exact);
    CHECK(minix_stack_build_at(argv,NULL,top-exact,top,frame,exact-1,&sp,&size,&ps)==E2BIG);
#endif
    return 0;
}
