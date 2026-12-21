#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/kernel/system.c").read_text()

code = '''
#include <assert.h>
#define EINVAL 22
#define TASK_Q 0
#define NR_SCHED_QUEUES 16
static int check(int priority) {
''' + src[src.index('if ((priority < TASK_Q'):src.index('if (quantum < 1')] + '''
    return 0;
}
int main(void) {
    assert(check(-2)==EINVAL && !check(-1) && !check(TASK_Q));
    assert(!check(NR_SCHED_QUEUES-1));
    assert(check(NR_SCHED_QUEUES)==EINVAL && check(NR_SCHED_QUEUES+1)==EINVAL);
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07r host fixtures passed")
