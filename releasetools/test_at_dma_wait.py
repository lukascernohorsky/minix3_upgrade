#!/usr/bin/env python3
"""Exercise actual ATA wait error-return path, plus poisoned command guards."""
from pathlib import Path
import re
import subprocess
import tempfile
root=Path(__file__).resolve().parents[1]
src=(root/"minix/drivers/storage/at_wini/at_wini.c").read_text()
def extract(name):
    m=re.search(r"static int "+name+r"\([^;]+?\)\s*\{",src,re.S)
    assert m, name
    i,depth=m.end(),1
    while depth:
        depth+=(src[i]=="{")-(src[i]=="}")
        i+=1
    return src[m.start():i]
for name in ("w_do_open","w_ioctl","com_out","com_out_ext","com_simple","w_reset","atapi_sendpacket"):
    # Some old definitions are K&R style; verify their explicit guards
    # directly within their function source instead of altering existing ABI.
    candidates=[m.start() for m in re.finditer(r"static int "+name+r"\(",src)]
    assert candidates,name
    start=candidates[-1]
    end=src.find("/*===========================================================================*",start)
    body=src[start:end if end!=-1 else len(src)]
    assert "dma_poisoned" in body, name
code=r'''
#include <stdint.h>
#include <stdio.h>
#include <assert.h>
#include <stdlib.h>
typedef uint32_t u32_t;
#define OK 0
#define ERR -1
#define ERR_BAD_SECTOR -2
#define IDENTIFIED 1
#define STATUS_ADMBSY 0x100
#define STATUS_BSY 0x80
#define STATUS_WF 0x20
#define STATUS_ERR 1
#define ERROR_BB 0x80
#define REG_ERROR 1
#define ANY 0
#define CLOCK 1
#define HARDWARE 2
#define _ENDPOINT_P(x) (x)
#define is_ipc_notify(x) (x)
#define panic(...) abort()
typedef struct { int m_source; struct { unsigned interrupts; } m_notify; } message;
static struct { unsigned state,w_status,base_cmd; } w,*w_wn=&w;
static int irq_io_error, receive_err, irq_err, source=HARDWARE, resets, timeouts, in_err;
static unsigned error_reg;
static int driver_receive(int who,message *m,int *ipc)
{
    assert(who==ANY);
    if(receive_err) return -1;
    m->m_source=source; m->m_notify.interrupts=1; *ipc=1; return 0;
}
static void w_timeout(void) { timeouts++; w.w_status=0; }
static void w_need_reset(void) { resets++; }
static void w_hw_int(unsigned irqs)
{
    assert(irqs==1);
    irq_io_error=irq_err;
    w.w_status=0;
}
static void blockdriver_mq_queue(message *m,int status)
{ (void)m; (void)status; abort(); }
static int w_waitfor(int mask,int val)
{ assert(mask==STATUS_BSY&&!val); return 1; }
static int sys_inb(unsigned port,u32_t *val)
{
    assert(port==w.base_cmd+REG_ERROR);
    if(in_err) return -1;
    *val=error_reg; return 0;
}
''' + extract("w_intr_wait") + extract("at_intr_wait") + r'''
int main(void)
{
    w.state=IDENTIFIED; w.w_status=STATUS_ADMBSY;
    assert(w_intr_wait()==OK&&!resets);
    w.w_status=STATUS_ADMBSY; receive_err=1;
    assert(w_intr_wait()==ERR&&resets==1);
    receive_err=0; irq_err=1; w.w_status=STATUS_ADMBSY;
    assert(w_intr_wait()==ERR&&resets==2);
    irq_err=0; source=CLOCK; w.w_status=STATUS_ADMBSY;
    assert(w_intr_wait()==ERR&&timeouts==1);
    source=HARDWARE; w.w_status=STATUS_ERR; in_err=1;
    assert(at_intr_wait()==ERR&&resets==3);
    in_err=0; error_reg=0xff; w.w_status=STATUS_ERR;
    assert(at_intr_wait()==ERR&&resets==4);
    error_reg=ERROR_BB; w.w_status=STATUS_ERR;
    assert(at_intr_wait()==ERR_BAD_SECTOR);
    puts("ATA active waiter routes receive/IRQ/status errors to cleanup");
    return 0;
}
'''
with tempfile.TemporaryDirectory() as d:
    c=Path(d)/"wait.c"; exe=Path(d)/"wait"
    c.write_text(code)
    subprocess.run(["cc","-std=c99","-Wall","-Wextra","-Werror",str(c),"-o",str(exe)],check=True)
    subprocess.run([str(exe)],check=True)
