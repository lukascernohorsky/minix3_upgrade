/* SPDX-License-Identifier: BSD-2-Clause
 * Bookkeeping for ordinary delayed stops of already admitted user
 * processes. No caller/target privileges are conferred by this helper.
 */
#ifndef NATIVE_PM_RUNCTL_H
#define NATIVE_PM_RUNCTL_H
#include <stdint.h>
/* Only the static INIT endpoint, in addition to ordinary allocated
 * user slots, is covered by PM's user signal lifecycle. */
static inline int
amd64_pm_runctl_slot(int slot, int endpoint, int first_dynamic, int nr_procs,
    int init_slot, int pm_supervised)
{
    return slot>=0 && slot<nr_procs &&
        (slot>=first_dynamic ||
         (slot==init_slot && endpoint==init_slot && pm_supervised));
}
struct amd64_pm_signal_stop {
    int32_t endpoint;
    int recorded;
};
static inline int
amd64_pm_delay_waiting(int receiving, int from_pm_or_vfs, int sending, int stopped)
{
    return receiving && from_pm_or_vfs && !sending && !stopped;
}
/* Record only a successful common handler result with an actual stop. */
static inline void
amd64_pm_signal_stopped(struct amd64_pm_signal_stop *s,int32_t endpoint,
    int success,int stopped)
{
    if (success && stopped) *s=(struct amd64_pm_signal_stop){endpoint,1};
}
static inline int
amd64_pm_signal_resume_matches(const struct amd64_pm_signal_stop *s,
    int32_t endpoint,int stopped)
{
    return s->recorded && s->endpoint==endpoint && stopped;
}
static inline void
amd64_pm_signal_stop_clear(struct amd64_pm_signal_stop *s,int32_t endpoint)
{
    if (s->recorded && s->endpoint==endpoint)
        *s=(struct amd64_pm_signal_stop){.endpoint=0,.recorded=0};
}
#endif
