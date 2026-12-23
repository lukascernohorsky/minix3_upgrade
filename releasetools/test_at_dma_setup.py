#!/usr/bin/env python3
"""Exercise actual setup/stop functions over mock MINIX syscalls."""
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
code=r'''
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <assert.h>
#include <limits.h>
#include "dma_prdt.h"
typedef uint32_t u32_t;
typedef int endpoint_t, cp_grant_id_t, spin_t;
typedef struct { uintptr_t iov_addr; size_t iov_size; } iovec_t;
struct vumap_vir { union { cp_grant_id_t vv_grant; uintptr_t vv_addr; }; size_t vv_size; };
struct vumap_phys { uint64_t vp_addr; size_t vp_size; };
struct wini { unsigned base_dma; };
static struct wini controller={0x100};
static struct wini *w_wn=&controller;
#define OK 0
#define SELF 100
#define VUA_READ 1
#define VUA_WRITE 2
#define MAPVEC_NR 64
#define N_PRDTE 4
#define PRDT_BYTES (sizeof(struct prdte)*N_PRDTE)
#define DMA_COMMAND 0
#define DMA_STATUS 2
#define DMA_PRDTP 4
#define DMA_CMD_START 1
#define DMA_ST_BM_ACTIVE 1
#define DMA_ST_INT 4
#define DMA_ST_ERROR 2
#define SPIN_FOR(spin,timeout) for (*(spin)=0; *(spin)<(timeout); ++*(spin))
static int timeout_usecs=4, dma_poisoned;
static struct prdte prdt[N_PRDTE];
static uint32_t prdt_phys=0x20000;
static unsigned calls, publishes, writes, reads;
static size_t want_offset, want_bytes;
static int want_access, mode, busy, fail_write, fail_read;
static int sys_vumap(endpoint_t e,struct vumap_vir *v,int vc,size_t off,int access,
 struct vumap_phys *p,int *count)
{
    assert(vc==1 && *count==MAPVEC_NR && access==want_access);
    assert(e==17 && v->vv_grant==42 && off==want_offset);
    assert(v->vv_size==off+want_bytes);
    calls++;
    if(mode==1) return -1;
    p[0].vp_addr=0xfffe; p[0].vp_size=2;
    p[1].vp_addr=0x30000; p[1].vp_size=want_bytes-2;
    *count=mode==2?1:2;
    return OK;
}
static int sys_inb(unsigned port,u32_t *value)
{
    assert(port==0x100 || port==0x102);
    reads++;
    if (fail_read) return -1;
    *value=port==0x102 && busy ? 1:0;
    return OK;
}
static int sys_outb(unsigned port,u32_t value)
{
    assert(port==0x100 || port==0x102);
    assert(port==0x100 ? value==0 : value==6);
    writes++;
    return fail_write ? -1:OK;
}
static int sys_outl(unsigned port,u32_t value)
{
    assert(port==0x104 && value==prdt_phys);
    publishes++;
    return OK;
}
''' + extract("stop_dma") + extract("setup_dma") + r'''
int main(void)
{
    unsigned bytes=512;
    iovec_t iov={42,512};
    want_offset=128; want_bytes=512; want_access=VUA_WRITE;
    assert(setup_dma(&bytes,17,&iov,1,128,0)==1);
    assert(calls==1&&publishes==1&&prdt[0].prdte_base==0xfffe &&
        prdt[1].prdte_base==0x30000&&prdt[1].prdte_count==510 &&
        prdt[1].prdte_flags==PRDTE_FL_EOT);
    want_access=VUA_READ;
    assert(setup_dma(&bytes,17,&iov,1,128,1)==1);
    mode=2;
    assert(!setup_dma(&bytes,17,&iov,1,128,1)&&publishes==2);
    mode=1;
    assert(!setup_dma(&bytes,17,&iov,1,128,1)&&publishes==2);
    mode=0; prdt_phys=0x2fff0;
    assert(!setup_dma(&bytes,17,&iov,1,128,1)&&publishes==2);
    prdt_phys=0x20000;
    assert(stop_dma(&controller));
    busy=1; assert(!stop_dma(&controller)&&dma_poisoned);
    assert(!setup_dma(&bytes,17,&iov,1,128,1)&&publishes==2);
    dma_poisoned=0; busy=0; fail_read=1;
    assert(!stop_dma(&controller)&&dma_poisoned);
    dma_poisoned=0; fail_read=0; fail_write=1;
    assert(!stop_dma(&controller)&&dma_poisoned);
    puts("ATA exact grant offsets/access, partial VUMAP, publication and DMA stop failures passed");
    return 0;
}
'''
driver=root/"minix/drivers/storage/at_wini"
with tempfile.TemporaryDirectory() as d:
    c=Path(d)/"fixture.c"; exe=Path(d)/"fixture"
    c.write_text(code)
    subprocess.run(["cc","-std=c99","-Wall","-Wextra","-Werror","-I",str(driver),
                    str(driver/"dma_prdt.c"),str(c),"-o",str(exe)],check=True)
    subprocess.run([str(exe)],check=True)
