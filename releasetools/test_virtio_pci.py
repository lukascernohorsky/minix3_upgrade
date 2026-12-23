#!/usr/bin/env python3
"""Host regressions for the modern VirtIO PCI capability decoder."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
LIB = ROOT / "minix/lib/libvirtio"
SOURCE = r"""
#include <assert.h>
#include <errno.h>
#include <stdint.h>
#include <string.h>
#include <stdio.h>
#include "virtio_pci.h"

static uint8_t c[256];
static struct virtio_pci_bar b[6];
static struct virtio_pci_layout l;

static void put32(unsigned off,uint32_t v) {
    for(unsigned i=0;i<4;i++) c[off+i]=(uint8_t)(v>>(i*8));
}
static void cap(unsigned pos,unsigned next,unsigned type,unsigned bar,
    uint32_t offset,uint32_t len) {
    c[pos]=9; c[pos+1]=next; c[pos+2]=type==2?20:16;
    c[pos+3]=type; c[pos+4]=bar; put32(pos+8,offset); put32(pos+12,len);
}
static void valid(void) {
    memset(c,0,sizeof(c)); memset(b,0,sizeof(b));
    c[0]=0xf4; c[1]=0x1a; c[2]=0x42; c[3]=0x10;
    c[6]=0x10; c[0x34]=0x40; b[4].size=0x10000; b[4].memory=1;
    cap(0x40,0x50,1,4,0,56);
    cap(0x50,0x64,2,4,0x1000,0x1000); put32(0x60,4);
    cap(0x64,0x74,3,4,0x2000,1);
    cap(0x74,0,4,4,0x3000,64);
}
static void reject(int err) {
    struct virtio_pci_layout before;
    memset(&l,0xa5,sizeof(l)); before=l;
    assert(virtio_pci_parse(c,b,&l)==err);
    assert(memcmp(&l,&before,sizeof(l))==0);
}
int main(void) {
    uint32_t offset;
    valid(); assert(virtio_pci_parse(c,b,&l)==0);
    assert(l.common.length==56 && l.notify.bar==4 && l.isr.offset==0x2000);
    assert(l.device.offset==0x3000 && l.notify_multiplier==4);
    assert(virtio_pci_notify_offset(&l,1,&offset)==0 && offset==0x1004);
    assert(virtio_pci_notify_offset(&l,1023,&offset)==0 && offset==0x1ffc);
    assert(virtio_pci_notify_offset(&l,1024,&offset)==EINVAL);
    valid(); put32(0x60,0);
    assert(virtio_pci_parse(c,b,&l)==0);
    assert(virtio_pci_notify_offset(&l,65535,&offset)==0 && offset==0x1000);
    valid(); c[0x75]=0x40; reject(EINVAL); /* cyclic pointer chain */
    valid(); c[0x41]=0x51; reject(EINVAL); /* unaligned next pointer */
    valid(); c[0x34]=0x3c; reject(EINVAL);
    valid(); c[0x34]=0xfc; c[0xfc]=9; c[0xfe]=16; c[0xff]=1; reject(EINVAL);
    valid(); c[0x52]=16; reject(EINVAL); /* truncated notify multiplier */
    valid(); c[0x44]=6; reject(EINVAL);
    valid(); put32(0x48,1); reject(EINVAL); /* common misaligned */
    valid(); put32(0x4c,55); reject(EINVAL); /* common config too short */
    valid(); put32(0x58,0xfffc); put32(0x5c,8); reject(EINVAL); /* BAR extent */
    valid(); put32(0x58,0xfffffffc); put32(0x5c,8); b[4].size=UINT64_MAX; reject(EINVAL);
    valid(); b[4].memory=0; reject(EINVAL);
    valid(); put32(0x60,3); reject(EINVAL); /* invalid multiplier */
    valid(); c[0x41]=0; reject(ENODEV); /* no notify/ISR */
    valid(); c[0]=0; reject(ENODEV);
    valid(); c[2]=0xff; reject(ENODEV);
    valid(); c[6]=0; reject(ENODEV);
    valid(); c[0x0e]=1; reject(ENODEV);
    valid(); c[0x65]=0; assert(virtio_pci_parse(c,b,&l)==0 && l.device.length==0);
    valid(); c[0x75]=0x84;
    cap(0x84,0,1,4,0x4000,56);
    assert(virtio_pci_parse(c,b,&l)==0 && l.common.offset==0);
    valid(); c[0x75]=0x84;
    cap(0x84,0,0xff,4,0,0);
    assert(virtio_pci_parse(c,b,&l)==0); /* unknown cap ignored */
    puts("VirtIO modern PCI capability and notification bounds fixtures passed");
    return 0;
}
"""

with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp)
    (path / "test.c").write_text(SOURCE)
    subprocess.run(["cc", "-std=c99", "-Wall", "-Wextra", "-Werror",
                    "-fsanitize=undefined", "-fno-sanitize-recover=all",
                    "-I", str(LIB), str(LIB / "virtio_pci.c"), str(path / "test.c"),
                    "-o", str(path / "test")], check=True)
    subprocess.run([str(path / "test")], check=True)
