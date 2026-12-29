/* Host-only fixture for actual kernel proc and stackframe validation. */
#include "../include/native_user_return.h"
#include <minix/endpoint.h>
#include <limits.h>
#include <string.h>

#define CHECK(expr) do { if (!(expr)) return __LINE__; } while (0)
int main(void)
{
    struct proc p, saved;
    struct stackframe_s external_frame;
    endpoint_t endpoint=_ENDPOINT(3,12);
    memset(&p,0,sizeof(p));
    p.p_magic=PMAGIC; p.p_nr=12; p.p_endpoint=endpoint;
    p.p_reg.cs=AMD64_NATIVE_UCODE;
    p.p_reg.ss=AMD64_NATIVE_UDATA;
    p.p_reg.pc=UINT64_C(0x100004000);
    p.p_reg.sp=UINT64_C(0x200005000);
    p.p_reg.psw=UINT64_C(0x202);
    p.p_seg.p_cr3=UINT64_C(0x300006000);
    p.p_seg.fs_base=UINT64_C(0x400007000);
    p.p_seg.gs_base=0;
    saved=p; external_frame=p.p_reg;
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,endpoint)==AMD64_USER_RETURN_OK);
    CHECK(!memcmp(&p,&saved,sizeof(p)));
    CHECK(minix_amd64_user_return_shape(NULL,&external_frame,endpoint)==AMD64_USER_RETURN_PROCESS);
    CHECK(minix_amd64_user_return_shape(&p,&external_frame,endpoint)==AMD64_USER_RETURN_FRAME);
    CHECK(minix_amd64_user_return_shape(&p,NULL,endpoint)==AMD64_USER_RETURN_FRAME);
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,_ENDPOINT(2,12))==AMD64_USER_RETURN_ENDPOINT);
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,INT_MAX)==AMD64_USER_RETURN_ENDPOINT);
    p.p_endpoint=ANY;
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,ANY)==AMD64_USER_RETURN_ENDPOINT);
    p=saved; p.p_endpoint=_ENDPOINT(3,13);
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,p.p_endpoint)==AMD64_USER_RETURN_ENDPOINT);
    p=saved; p.p_nr=-1;
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,endpoint)==AMD64_USER_RETURN_PROCESS);
    p=saved; p.p_nr=NR_PROCS;
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,endpoint)==AMD64_USER_RETURN_PROCESS);
    p=saved; p.p_magic=0;
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,endpoint)==AMD64_USER_RETURN_PROCESS);
    p=saved; p.p_rts_flags=RTS_RECEIVING;
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,endpoint)==AMD64_USER_RETURN_BLOCKED);
    p=saved; p.p_reg.cs=AMD64_NATIVE_KCODE;
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,endpoint)==AMD64_USER_RETURN_SELECTOR);
    p=saved; p.p_reg.ss=AMD64_NATIVE_KDATA;
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,endpoint)==AMD64_USER_RETURN_SELECTOR);
    p=saved; p.p_reg.cs|=UINT64_C(1)<<32;
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,endpoint)==AMD64_USER_RETURN_SELECTOR);
    p=saved; p.p_reg.psw=UINT64_C(0x10202); /* interrupted CPL3 with RF */
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,endpoint)==AMD64_USER_RETURN_OK);
    p=saved; p.p_reg.psw=UINT64_C(0x250fd7);
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,endpoint)==AMD64_USER_RETURN_OK);
    const uint64_t bad_flags[]={UINT64_C(0x3202),UINT64_C(0x1202),UINT64_C(0x30202),UINT64_C(0x4202),UINT64_C(0x20202),
        UINT64_C(0x80202),UINT64_C(0x100202),UINT64_C(0x8000000000000202),UINT64_C(2),UINT64_C(0x200),UINT64_C(0x20a)};
    for (unsigned i=0;i<sizeof(bad_flags)/sizeof(bad_flags[0]);i++) {
        p=saved; p.p_reg.psw=bad_flags[i];
        CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,endpoint)==AMD64_USER_RETURN_FLAGS);
    }
    const uint64_t bad_addr[]={0,UINT64_C(0x0000800000000000),UINT64_C(0xffff800000001000)};
    for (unsigned i=0;i<sizeof(bad_addr)/sizeof(bad_addr[0]);i++) {
        p=saved; p.p_reg.pc=bad_addr[i];
        CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,endpoint)==AMD64_USER_RETURN_ADDRESS);
        p=saved; p.p_reg.sp=bad_addr[i];
        CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,endpoint)==AMD64_USER_RETURN_ADDRESS);
    }
    p=saved; p.p_seg.fs_base=UINT64_C(0xffff800000001000);
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,endpoint)==AMD64_USER_RETURN_ADDRESS);
    p=saved; p.p_seg.gs_base=UINT64_C(0x0000800000000000);
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,endpoint)==AMD64_USER_RETURN_ADDRESS);
    p=saved; p.p_seg.p_cr3=0;
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,endpoint)==AMD64_USER_RETURN_CR3);
    p=saved; p.p_seg.p_cr3|=1;
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,endpoint)==AMD64_USER_RETURN_CR3);
    p=saved; p.p_seg.p_cr3=UINT64_C(0x0010000000000000);
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,endpoint)==AMD64_USER_RETURN_CR3);
    p=saved; p.p_endpoint=_ENDPOINT(_ENDPOINT_MAX_GENERATION,12);
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,p.p_endpoint)==AMD64_USER_RETURN_OK);
    p=saved;
    CHECK(minix_amd64_user_return_shape(&p,&p.p_reg,endpoint)==AMD64_USER_RETURN_OK);
    CHECK(!memcmp(&p,&saved,sizeof(p)));
    return 0;
}
