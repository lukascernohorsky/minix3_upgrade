/* Host regression of the actual native bounded frame walker. Fixture only:
 * reads from a local inert array; no real user or kernel address is read. */
#include "native_stacktrace.h"
#include <string.h>
#include <stdint.h>

struct fixture {
    uintptr_t frames[2*(AMD64_TRACE_LIMIT+1)];
    uintptr_t emitted[AMD64_TRACE_LIMIT];
    unsigned reads, count;
    int unavailable;
};

static int
read_frame(void *arg, uintptr_t fp, uintptr_t pair[2])
{
    struct fixture *f=arg;
    uintptr_t low=(uintptr_t)f->frames, high=low+sizeof(f->frames);
    ++f->reads;
    if (f->unavailable || fp<low || fp>=high || sizeof(uintptr_t)*2>high-fp)
        return -1;
    memcpy(pair,(const void *)fp,2*sizeof(*pair));
    return 0;
}

static void
emit(void *arg, uintptr_t pc)
{
    struct fixture *f=arg;
    if (f->count<AMD64_TRACE_LIMIT) f->emitted[f->count++]=pc;
}

#define CHECK(c,n) do { if (!(c)) return (n); } while (0)
#define PC_LOW UINT64_C(0x100000000)
#define PC_HIGH UINT64_C(0x100001000)

static enum amd64_trace_result
run(struct fixture *f, uintptr_t fp, uintptr_t low, uintptr_t high)
{
    f->reads=f->count=0;
    return amd64_trace_frames(fp,low,high,PC_LOW,PC_HIGH,read_frame,emit,f);
}

int main(void)
{
    struct fixture f={0};
    uintptr_t low=(uintptr_t)f.frames, high=low+sizeof(f.frames);
    f.frames[0]=low+2*sizeof(uintptr_t);
    f.frames[1]=PC_LOW+1;
    f.frames[2]=0;
    f.frames[3]=PC_LOW+2;
    CHECK(run(&f,low,low,high)==AMD64_TRACE_END &&
        f.reads==2 && f.count==2 &&
        f.emitted[0]==PC_LOW+1 && f.emitted[1]==PC_LOW+2,1);
    CHECK(run(&f,0,low,high)==AMD64_TRACE_END && f.reads==0,2);
    CHECK(run(&f,low+1,low,high)==AMD64_TRACE_BOUNDS && f.reads==0,3);
    CHECK(run(&f,high-sizeof(uintptr_t),low,high)==AMD64_TRACE_BOUNDS && f.reads==0,4);
    CHECK(run(&f,low,high,low)==AMD64_TRACE_BOUNDS && f.reads==0,5);
    f.unavailable=1;
    CHECK(run(&f,low,low,high)==AMD64_TRACE_UNAVAILABLE && f.reads==1 && f.count==0,6);
    f.unavailable=0;
    f.frames[1]=PC_HIGH;
    CHECK(run(&f,low,low,high)==AMD64_TRACE_BOUNDS && f.count==0,7);
    f.frames[1]=PC_LOW+1;
    f.frames[0]=low;
    CHECK(run(&f,low,low,high)==AMD64_TRACE_BOUNDS && f.reads==1 && f.count==1,8);
    f.frames[0]=low+sizeof(uintptr_t);
    CHECK(run(&f,low,low,high)==AMD64_TRACE_BOUNDS && f.reads==1 && f.count==1,9);
    for (unsigned i=0;i<AMD64_TRACE_LIMIT+1;++i) {
        f.frames[2*i]=i<AMD64_TRACE_LIMIT ? low+(2*i+2)*sizeof(uintptr_t):0;
        f.frames[2*i+1]=PC_LOW+i;
    }
    CHECK(run(&f,low,low,high)==AMD64_TRACE_LIMIT_REACHED &&
        f.reads==AMD64_TRACE_LIMIT && f.count==AMD64_TRACE_LIMIT,10);
    f.frames[2*(AMD64_TRACE_LIMIT-1)]=0;
    CHECK(run(&f,low,low,high)==AMD64_TRACE_END && f.count==AMD64_TRACE_LIMIT,11);
    return 0;
}
