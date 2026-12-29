#ifndef AMD64_TEST_RUNCOM_WAIT_H
#define AMD64_TEST_RUNCOM_WAIT_H

/* Firmware qualification observer only. The real INIT/PM own wait semantics.
 * A request from INIT and its matching PM reply are required; an unrelated
 * child, failed wait, stopped child or address-space release is not success. */
#include <sys/wait.h>

enum runcom_wait_result {
    RUNCOM_WAIT_NONE,
    RUNCOM_WAIT_STOPPED,
    RUNCOM_WAIT_COMPLETE,
    RUNCOM_WAIT_FAILED
};
struct runcom_wait_observation {
    int pending, complete;
};

static inline void
runcom_wait_requested(struct runcom_wait_observation *state)
{
    if (!state->complete)
        state->pending=1;
}

static inline enum runcom_wait_result
runcom_wait_replied(struct runcom_wait_observation *state,
    int expected_pid, int reply_pid, int status)
{
    if (!state->pending || state->complete)
        return RUNCOM_WAIT_NONE;
    state->pending=0;
    if (expected_pid<=1 || reply_pid!=expected_pid)
        return RUNCOM_WAIT_NONE;
    if (WIFSTOPPED(status))
        return RUNCOM_WAIT_STOPPED;
#ifdef WIFCONTINUED
    if (WIFCONTINUED(status))
        return RUNCOM_WAIT_NONE;
#endif
    if (!WIFEXITED(status) || WEXITSTATUS(status)!=0)
        return RUNCOM_WAIT_FAILED;
    state->complete=1;
    return RUNCOM_WAIT_COMPLETE;
}
#endif
