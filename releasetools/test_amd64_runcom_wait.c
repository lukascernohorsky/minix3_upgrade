/* Host-only test of the ordinary wait observation, no target execution. */
#include "amd64_transfer/runcom_wait.h"
#include <assert.h>

int main(void)
{
    struct runcom_wait_observation w={0};
    const int pid=42;
    assert(runcom_wait_replied(&w,pid,pid,0)==RUNCOM_WAIT_NONE);
    runcom_wait_requested(&w);
    assert(runcom_wait_replied(&w,pid,43,0)==RUNCOM_WAIT_NONE);
    assert(!w.complete && !w.pending);
    assert(runcom_wait_replied(&w,pid,pid,0)==RUNCOM_WAIT_NONE);
    runcom_wait_requested(&w);
    assert(runcom_wait_replied(&w,pid,-1,0)==RUNCOM_WAIT_NONE);
    assert(!w.complete);
    runcom_wait_requested(&w);
    assert(runcom_wait_replied(&w,pid,pid,(19<<8)|0177)==RUNCOM_WAIT_STOPPED);
    assert(!w.complete);
    runcom_wait_requested(&w);
    assert(runcom_wait_replied(&w,pid,pid,2<<8)==RUNCOM_WAIT_FAILED);
    assert(!w.complete);
    runcom_wait_requested(&w);
    assert(runcom_wait_replied(&w,pid,pid,15)==RUNCOM_WAIT_FAILED);
    assert(!w.complete);
    runcom_wait_requested(&w);
    assert(runcom_wait_replied(&w,pid,pid,0)==RUNCOM_WAIT_COMPLETE);
    assert(w.complete && !w.pending);
    runcom_wait_requested(&w);
    assert(runcom_wait_replied(&w,pid,pid,0)==RUNCOM_WAIT_NONE);
    assert(w.complete && !w.pending);
    w=(struct runcom_wait_observation){0};
    runcom_wait_requested(&w);
    assert(runcom_wait_replied(&w,1,1,0)==RUNCOM_WAIT_NONE);
    return 0;
}
