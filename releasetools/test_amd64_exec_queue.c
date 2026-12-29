/* SPDX-License-Identifier: BSD-2-Clause */
#include <assert.h>
#include <stdio.h>
#define PM_NATIVE_EXEC_QUEUE_CAPACITY 4
#include "native_exec_queue.h"
int main(void)
{
    struct pm_native_exec_queue q={0};
    int32_t next=-1;
    assert(!pm_native_exec_dequeue(&q,&next) && next==-1);
    assert(pm_native_exec_enqueue(&q,1));
    assert(pm_native_exec_enqueue(&q,2));
    assert(!pm_native_exec_enqueue(&q,1));
    assert(pm_native_exec_dequeue(&q,&next) && next==1);
    assert(pm_native_exec_enqueue(&q,3));
    assert(pm_native_exec_enqueue(&q,4));
    assert(pm_native_exec_enqueue(&q,5));
    assert(!pm_native_exec_enqueue(&q,6));
    for (int32_t expected=2;expected<=5;expected++)
        assert(pm_native_exec_dequeue(&q,&next) && next==expected);
    assert(!pm_native_exec_dequeue(&q,&next));
    assert(pm_native_exec_enqueue(&q,17));
    assert(pm_native_exec_dequeue(&q,&next) && next==17);
    puts("PASS: native exec queue FIFO, duplicate/full refusal, wrap and reuse");
    return 0;
}
