#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/servers/sched/schedule.c").read_text()

assert src.count('start_on_cpu(rmp)') == 1
code = '''
#include <assert.h>
#include <stdio.h>
#define CONFIG_SMP 1
#define CONFIG_MAX_CPUS 4
#define OK 0
#define EBADCPU 1
#define IN_USE 1
#define RS_PROC_NR 5
#define USER_Q 7
#define EBADEPT 8
#define EPERM 9
#define accept_message(m) 1
#define sched_isokendpt(e,p) (*(p)=0)
struct schedproc {unsigned cpu, flags, priority, max_priority, time_slice; int parent, endpoint;} schedproc[2];
typedef struct {struct {int endpoint;} m_lsys_sched_scheduling_stop;} message;
static struct {unsigned processors_count, bsp_id;} machine = {3,1};
static int mask, calls, error, last;
static int sys_schedule(int ep, int p, int q, int cpu, int nice) {
    (void)ep; (void)p; (void)q; (void)nice;
    calls++; last=cpu;
    return cpu>=0 && (mask & (1<<cpu)) ? EBADCPU : error;
}
''' + src[src.index('static int schedule_process'):src.index('int do_noquantum')] + src[src.index('int do_stop_scheduling'):src.index('int do_start_scheduling')] + src[src.rindex('static int schedule_process'):src.index('void init_scheduling')] + '''
int main(void) {
    struct schedproc *a=schedproc, *b=a+1;
    message m={0};
    assert(start_on_cpu(a)==0 && a->cpu==0 && cpu_proc[0]==1);
    assert(schedule_process_local(a)==0 && last==-1 && a->cpu==0 && cpu_proc[0]==1);
    assert(start_on_cpu(b)==0 && b->cpu==2 && cpu_proc[2]==1);
    assert(do_stop_scheduling(&m)==0 && cpu_proc[0]==0);
    a->parent=RS_PROC_NR;
    assert(start_on_cpu(a)==0 && a->cpu==1 && cpu_proc[1]==1);
    assert(do_stop_scheduling(&m)==0 && cpu_proc[1]==0);
    a->parent=0; error=42;
    assert(start_on_cpu(a)==42 && !a->flags && !cpu_proc[0]);
    error=0; mask=5; calls=0;
    assert(start_on_cpu(a)==0 && calls==3 && a->cpu==1);
    assert(cpu_proc[2]==1 && do_stop_scheduling(&m)==0);
    mask=7; calls=0;
    assert(start_on_cpu(a)==EBADCPU && calls==3 && !a->flags);
    machine.processors_count=1; machine.bsp_id=0; calls=0;
    assert(start_on_cpu(a)==EBADCPU && calls==1);
    mask=0;
    assert(start_on_cpu(a)==0 && a->cpu==0 && do_stop_scheduling(&m)==0);
    machine.processors_count=5;
    assert(start_on_cpu(a)==EBADCPU);
    return 0;
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07p host fixtures passed")
