#include <stdint.h>
#include <stdio.h>
#include <fenv.h>
#include <stdalign.h>
#include "context.h"
static struct mthread_native_context main_ctx, worker_ctx;
static alignas(16) unsigned char worker_stack[16384];
static int phase, failed;
static void worker(void)
{
    volatile int local=41;
    register unsigned long saved __asm__("r12")=0x1234abcdUL;
    if (fesetround(FE_DOWNWARD)) failed=1;
    phase=1;
    __asm__ volatile("" : "+r"(saved));
    mthread_native_swap(&worker_ctx,&main_ctx);
    __asm__ volatile("" : "+r"(saved));
    if (phase!=2 || local!=41 || saved!=0x1234abcdUL ||
        fegetround()!=FE_DOWNWARD) failed=1;
    phase=3;
    mthread_native_swap(&worker_ctx,&main_ctx);
}
int main(void)
{
    if (mthread_native_init(&worker_ctx,worker_stack,32,worker)==0 ||
        mthread_native_init(&worker_ctx,NULL,sizeof(worker_stack),worker)==0 ||
        mthread_native_init(&worker_ctx,worker_stack,sizeof(worker_stack),worker)!=0)
        return 1;
    if (fesetround(FE_TONEAREST)) return 2;
    mthread_native_swap(&main_ctx,&main_ctx);
    mthread_native_swap(&main_ctx,&worker_ctx);
    if (phase!=1 || fegetround()!=FE_TONEAREST || failed) return 3;
    if (fesetround(FE_UPWARD)) return 4;
    phase=2; mthread_native_swap(&main_ctx,&worker_ctx);
    if (phase!=3 || fegetround()!=FE_UPWARD || failed) return 5;
    puts("PASS cooperative stack switching, register and FP control, invalid stack checks");
    return 0;
}
