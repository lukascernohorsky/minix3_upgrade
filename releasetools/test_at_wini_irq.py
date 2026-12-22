#!/usr/bin/env python3
"""Exercise the actual ATA channel interrupt callback with mock registers."""
from pathlib import Path
import re
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
src = Path(sys.argv[1]).read_text() if len(sys.argv)>1 else (root / "minix/drivers/storage/at_wini/at_wini.c").read_text()
start = src.index("static void w_hw_int(unsigned int irqs)\n{")
end = src.index("\n\n#define STSTR", start)
assert "w_hw_int(m.m_notify.interrupts);" in src
fixture = r'''
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <limits.h>
#define MAX_DRIVES 4
#define REG_STATUS 7
#define DMA_STATUS 2
#define DMA_ST_INT 4
#define OK 0
#define IGNORING 1
typedef uint32_t u32_t;
struct wini {
    unsigned state, w_status, base_cmd, base_dma, native, dma_intseen;
    int irq_hook_id;
    unsigned irq_notify_id;
} wini[4], *w_wn;
static unsigned reads[4], dma_acks[2], reenables;
static unsigned seq, last_read, enable_order;
static int irq_io_error, fail_enable;
static unsigned fail_port, fail_ack_port, float_port;
static int sys_inb(unsigned port, u32_t *val) {
    if (port==fail_port) return -1;
    if (port==float_port) { *val=0xff; return OK; }
    switch (port) {
    case 0x1f7: ++reads[0]; *val=0x40; break;
    case 0x177: ++reads[1]; *val=0x48; break;
    case 0xc002: ++reads[2]; *val=DMA_ST_INT; break;
    case 0xc00a: ++reads[3]; *val=DMA_ST_INT; break;
    default: abort();
    }
    last_read=++seq; return OK;
}
static int sys_outb(unsigned port, unsigned val) {
    assert(val==DMA_ST_INT);
    if (port==fail_ack_port) return -1;
    if (port==0xc002) ++dma_acks[0];
    else if (port==0xc00a) ++dma_acks[1];
    else abort();
    return OK;
}
static int sys_irqenable(int *hook) {
    assert(*hook==17); ++reenables; enable_order=++seq; return fail_enable ? -1 : OK;
}
#define panic(...) abort()
'''
tests = r'''
int main(void) {
    wini[0]=(struct wini){.base_cmd=0x1f0,.base_dma=0xc000,.irq_hook_id=17,.irq_notify_id=0};
    wini[1]=wini[0];
    wini[2]=(struct wini){.base_cmd=0x170,.base_dma=0xc008,.irq_hook_id=18,.irq_notify_id=1,.state=IGNORING};
    wini[3]=wini[2];
    w_wn=&wini[1]; w_wn->w_status=0x100;
    w_hw_int(2);
    assert(reads[0]==0 && reads[1]==1 && reads[2]==0 && reads[3]==1);
    assert(dma_acks[0]==0 && dma_acks[1]==1 && reenables==0);
    assert(w_wn->w_status==0x100 && !w_wn->dma_intseen);
    w_hw_int(1);
    assert(reads[0]==1 && reads[2]==1 && dma_acks[0]==1);
    assert(w_wn->w_status==0x40 && w_wn->dma_intseen && reenables==0);
    w_hw_int(8); assert(reads[0]==1 && reads[1]==1);
    wini[0].native=wini[2].native=1;
    wini[2].irq_notify_id=0; wini[2].irq_hook_id=17;
    w_hw_int(1);
    assert(reads[0]==2 && reads[1]==2 && reenables==1 && enable_order>last_read);
    wini[0].base_dma=0; w_wn=NULL;
    w_hw_int(1);
    assert(reads[0]==3 && reads[2]==2 && reenables==2);
    /* Regression: failed status/ack while DMA active must reach the
     * request's stop path, not panic inside this callback. */
    wini[0].base_dma=0xc000; w_wn=&wini[1];
    fail_port=0x1f7; irq_io_error=0;
    w_hw_int(1);
    assert(irq_io_error && reenables==2);
    fail_port=0xc002; irq_io_error=0; w_wn->dma_intseen=0;
    w_hw_int(1); assert(irq_io_error && !w_wn->dma_intseen && reenables==2);
    fail_port=0; fail_ack_port=0xc002; irq_io_error=0;
    w_hw_int(1); assert(irq_io_error && !w_wn->dma_intseen && reenables==2);
    fail_ack_port=0; float_port=0xc002; irq_io_error=0;
    w_hw_int(1); assert(irq_io_error && !w_wn->dma_intseen && reenables==2);
    float_port=0; fail_enable=1; irq_io_error=0;
    w_hw_int(1); assert(irq_io_error && reenables==3);
    fail_enable=0; irq_io_error=0;
    wini[0].irq_notify_id=wini[2].irq_notify_id=sizeof(unsigned)*CHAR_BIT;
    w_hw_int(1); assert(!irq_io_error && reenables==3);
    puts("ATA channel IRQ routing, rearm, I/O errors and invalid IRQ ID: OK");
}
'''
with tempfile.TemporaryDirectory() as tmp:
    c = Path(tmp) / "irq.c"
    exe = Path(tmp) / "irq"
    c.write_text(fixture + src[start:end] + tests)
    subprocess.run(["cc", "-Wall", "-Wextra", "-Werror", str(c), "-o", str(exe)], check=True)
    subprocess.run([str(exe)], check=True)
