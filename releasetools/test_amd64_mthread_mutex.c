/* Exercise the normal VFS/threads.h errno contract against real
 * libmthread mutex and queue objects. Only the uncontended/trylock
 * path is exercised; the scheduler is deliberately never entered. */
#include <minix/mthread.h>
#include "global.h"
#include "proto.h"

#ifndef _SYSTEM
#error "Compile the consumer with VFS's system errno convention"
#endif
_Static_assert(EDEADLK < 0 && EBUSY < 0 && EPERM < 0,
    "VFS expects negative system errno and positive mthread return values");

mthread_thread_t current_thread = MAIN_THREAD;
int no_threads = 1;
mthread_tcb_t mainthread = {.m_tid=MAIN_THREAD,.m_state=MS_RUNNABLE};
static mthread_tcb_t worker = {.m_tid=0,.m_state=MS_RUNNABLE};

__dead void mthread_panic_s(void) { abort(); }
mthread_tcb_t *mthread_find_tcb(mthread_thread_t thread)
{
    if (thread == MAIN_THREAD) return &mainthread;
    if (thread == 0) return &worker;
    abort();
}
void mthread_suspend(mthread_state_t state) { (void)state; abort(); }
void mthread_unsuspend(mthread_thread_t thread) { (void)thread; abort(); }

int main(void)
{
    mthread_mutex_t lock = NULL;
    if (mthread_mutex_init(&lock,NULL) != 0) return 1;
    if (mthread_mutex_trylock(&lock) != 0) return 2;
    /* Identical return-value contract to close_filp in VFS. */
    if (mthread_mutex_trylock(&lock) != -EDEADLK) return 3;
    if (mthread_mutex_lock(&lock) != -EDEADLK) return 4;
    current_thread = 0;
    if (mthread_mutex_trylock(&lock) != -EBUSY) return 5;
    if (mthread_mutex_unlock(&lock) != -EPERM) return 6;
    if (mthread_mutex_destroy(&lock) != -EBUSY) return 7;
    current_thread = MAIN_THREAD;
    if (mthread_mutex_unlock(&lock) != 0) return 8;
    current_thread = 0;
    if (mthread_mutex_trylock(&lock) != 0) return 9;
    if (mthread_mutex_trylock(&lock) != -EDEADLK) return 10;
    if (mthread_mutex_unlock(&lock) != 0) return 11;
    if (mthread_mutex_destroy(&lock) != 0 || lock != NULL) return 12;
    puts("PASS actual libmthread positive errno and VFS negative errno ownership contract");
    return 0;
}
