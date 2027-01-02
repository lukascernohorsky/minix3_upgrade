/* SPDX-License-Identifier: BSD-2-Clause */
#include <assert.h>
#include <stdio.h>
#include "native_pm_runctl.h"
int main(void)
{
    struct amd64_pm_signal_stop s={0};
    assert(amd64_pm_runctl_slot(11,11,12,256,11,1));
    assert(!amd64_pm_runctl_slot(11,267,12,256,11,1));
    assert(!amd64_pm_runctl_slot(11,11,12,256,11,0));
    assert(!amd64_pm_runctl_slot(10,10,12,256,11,1));
    assert(!amd64_pm_runctl_slot(-1,-1,12,256,11,1));
    assert(!amd64_pm_runctl_slot(256,256,12,256,11,1));
    assert(amd64_pm_runctl_slot(12,268,12,256,11,1));
    assert(amd64_pm_delay_waiting(1,1,0,0));
    assert(!amd64_pm_delay_waiting(0,1,0,0));
    assert(!amd64_pm_delay_waiting(1,0,0,0));
    assert(!amd64_pm_delay_waiting(1,1,1,0));
    assert(!amd64_pm_delay_waiting(1,1,0,1));
    assert(!amd64_pm_signal_resume_matches(&s,7,1));
    amd64_pm_signal_stopped(&s,7,0,1);
    assert(!amd64_pm_signal_resume_matches(&s,7,1));
    amd64_pm_signal_stopped(&s,7,1,0);
    assert(!amd64_pm_signal_resume_matches(&s,7,1));
    amd64_pm_signal_stopped(&s,7,1,1);
    assert(amd64_pm_signal_resume_matches(&s,7,1));
    assert(!amd64_pm_signal_resume_matches(&s,8,1));
    assert(!amd64_pm_signal_resume_matches(&s,7,0));
    amd64_pm_signal_stop_clear(&s,8);
    assert(amd64_pm_signal_resume_matches(&s,7,1));
    amd64_pm_signal_stop_clear(&s,7);
    assert(!amd64_pm_signal_resume_matches(&s,7,1));
    puts("PASS: native PM blocked-user delayed stop and exact recorded resume");
    return 0;
}
