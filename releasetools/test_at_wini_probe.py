#!/usr/bin/env python3
"""Exercise hardware-independent ATA IDENTIFY result and timeout handling."""
from pathlib import Path
import subprocess
import tempfile
root=Path(__file__).resolve().parents[1]
src=(root/"minix/drivers/storage/at_wini/at_wini.c").read_text()
begin=src.index("enum identify_result {")
end=src.index("static int w_identify(void)\n{",begin)
fixture=r'''
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
typedef unsigned u32_t;
typedef int spin_t;
#define SPIN_FOR(s,t) for (*(s)=0; *(s)<(t); ++*(s))
#define STATUS_BSY 0x80
#define STATUS_DRQ 0x08
#define STATUS_ERR 1
#define STATUS_WF 0x20
#define REG_STATUS 7
#define OK 0
#define panic(...) abort()
static int timeout_usecs=4, resets, at;
static unsigned vals[4];
static struct { unsigned base_cmd,w_status; } w, *w_wn=&w;
static int sys_inb(unsigned port,unsigned *status) {
    (void)port; *status=vals[at++]; return OK;
}
static void w_need_reset(void) { ++resets; }
'''
tests=r'''
int main(void) {
    vals[0]=0; assert(w_identify_data()==ID_ABSENT && at==1 && !resets);
    at=0; vals[0]=0xff; assert(w_identify_data()==ID_ABSENT && at==1 && !resets);
    at=0; vals[0]=STATUS_ERR; assert(w_identify_data()==ID_REJECTED && at==1 && !resets);
    at=0; vals[0]=STATUS_BSY|STATUS_DRQ; vals[1]=STATUS_DRQ;
    assert(w_identify_data()==ID_READY && at==2 && !resets);
    at=0; for(int i=0;i<4;i++) vals[i]=STATUS_BSY;
    assert(w_identify_data()==ID_REJECTED && at==4 && resets==1);
    puts("ATA IDENTIFY: absent, floating, packet rejection, busy/DRQ and timeout: OK");
}
'''
with tempfile.TemporaryDirectory() as tmp:
    c=Path(tmp)/"test.c"; exe=Path(tmp)/"test"
    c.write_text(fixture+src[begin:end]+tests)
    subprocess.run(["cc","-Wall","-Wextra","-Werror",str(c),"-o",str(exe)],check=True)
    subprocess.run([str(exe)],check=True)
assert "w_timeout(); /* a.o. set w_status */\n\t\t\t\t\treturn ERR;" in src
assert src.count("if (w_intr_wait() != OK)") == 3
