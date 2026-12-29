/* SPDX-License-Identifier: BSD-2-Clause
 * Bounded FIFO for the single native executable-image staging transaction.
 * Items are endpoint values, not process-slot numbers. The PM server
 * retains and validates the corresponding normal request separately.
 */
#ifndef PM_NATIVE_EXEC_QUEUE_H
#define PM_NATIVE_EXEC_QUEUE_H
#include <stdint.h>
#include <stddef.h>
#ifndef PM_NATIVE_EXEC_QUEUE_CAPACITY
#error "define PM_NATIVE_EXEC_QUEUE_CAPACITY"
#endif
struct pm_native_exec_queue {
    int32_t items[PM_NATIVE_EXEC_QUEUE_CAPACITY];
    unsigned head, count;
};
static inline int
pm_native_exec_enqueue(struct pm_native_exec_queue *q,int32_t endpoint)
{
    if (q->count>=PM_NATIVE_EXEC_QUEUE_CAPACITY) return 0;
    for (unsigned i=0;i<q->count;i++)
        if (q->items[(q->head+i)%PM_NATIVE_EXEC_QUEUE_CAPACITY]==endpoint)
            return 0;
    q->items[(q->head+q->count)%PM_NATIVE_EXEC_QUEUE_CAPACITY]=endpoint;
    ++q->count;
    return 1;
}
static inline int
pm_native_exec_dequeue(struct pm_native_exec_queue *q,int32_t *endpoint)
{
    if (!q->count) return 0;
    *endpoint=q->items[q->head];
    q->head=(q->head+1)%PM_NATIVE_EXEC_QUEUE_CAPACITY;
    --q->count;
    return 1;
}
#endif
