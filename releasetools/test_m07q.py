#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/servers/sched/schedule.c").read_text()

code = '''
#include <assert.h>
#include <stdio.h>
#define OK 0
#define EBADEPT 1
#define MIN_USER_Q 15
#define IN_USE 1
#define NR_PROCS 1
#define sched_isokendpt(e,p) (*(p)=0)
#define sys_setalarm(t,x) 0
#define panic(...) assert(0)
typedef struct {unsigned m_source;} message;
struct schedproc {unsigned flags,priority,max_priority;} schedproc[1]={{1,8,6}};
static int error=3;
#define schedule_process_local(p) error
''' + src[src.index('int do_noquantum'):src.index('int do_stop_scheduling')] + src[src.index('void balance_queues'):] + '''
int main(void) {
    message m={0};
    assert(do_noquantum(&m)==3 && schedproc->priority==8);
    balance_queues(); assert(schedproc->priority==8);
    error=0;
    assert(do_noquantum(&m)==0 && schedproc->priority==9);
    balance_queues(); assert(schedproc->priority==8);
    schedproc->priority=15;
    assert(do_noquantum(&m)==0 && schedproc->priority==15);
    return 0;
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07q host fixtures passed")
