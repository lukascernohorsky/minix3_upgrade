/* SPDX-License-Identifier: BSD-2-Clause
 * Bookkeeping for ordinary delayed stops of already admitted user
 * processes. No caller/target privileges are conferred by this helper.
 */
#ifndef NATIVE_PM_RUNCTL_H
#define NATIVE_PM_RUNCTL_H
#include <stdint.h>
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
    if (s->recorded && s->endpoint==endpoint) *s=(struct amd64_pm_signal_stop){0};
}
#endif
