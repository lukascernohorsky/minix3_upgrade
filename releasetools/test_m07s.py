#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/servers/mib/kern.c").read_text()

start = src.index('mib_kern_cp_time(')
code = '''
#include <assert.h>
#include <stdint.h>
#include <string.h>
#include <errno.h>
#define OK 0
#define CONFIG_MAX_CPUS 4
#define MINIX_CPUSTATES 2
#define __unused __attribute__((unused))
struct mib_call {int call_namelen, call_name[1];};
struct mib_node; struct mib_newp;
struct mib_oldp {size_t size; uint64_t data[8];};
#define mib_getoldlen(o) ((o)->size)
static int fault;
static int sys_getcputicks(uint64_t *t, unsigned cpu) {
    if (fault) return EIO;
    if (cpu!=0 && cpu!=2) return EINVAL;
    t[0]=cpu+1; t[1]=cpu+2; return 0;
}
static int mib_copyout(struct mib_oldp *o,size_t pos,void *data,size_t len) {
    assert(pos+len<=o->size);
    memcpy((char *)o->data+pos,data,len); return len;
}
static int ''' + src[start:src.index('\n}',start)+2] + '''
int main(void) {
    struct mib_call c={0};
    struct mib_oldp out={16,{0}};
    uint64_t want[]={1,2,0,0,3,4,0,0};
    assert(mib_kern_cp_time(&c,NULL,&out,NULL)==16);
    assert(out.data[0]==4 && out.data[1]==6);
    out.size=64;
    assert(mib_kern_cp_time(&c,NULL,&out,NULL)==64);
    assert(!memcmp(out.data,want,64));
    c.call_namelen=1; c.call_name[0]=1;
    assert(mib_kern_cp_time(&c,NULL,&out,NULL)==EINVAL);
    c.call_namelen=0; fault=1;
    assert(mib_kern_cp_time(&c,NULL,&out,NULL)==EIO);
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m07s host fixtures passed")
