#!/usr/bin/env python3
"""Exercise actual PCI BAR probe helper with failed/ignored config operations."""
from pathlib import Path
import re
import subprocess
import sys
import tempfile

root=Path(__file__).resolve().parents[1]
src=Path(sys.argv[1]).read_text() if len(sys.argv)>1 else (root/"minix/drivers/bus/pci/pci.c").read_text()
m=re.search(r"static int\s+probe_bar_size\([^)]*\)\s*\{",src)
assert m
i,depth=m.end(),1
while depth:
    depth+=(src[i]=="{")-(src[i]=="}")
    i+=1
helper=src[m.start():i]
code=r'''
#include <stdint.h>
#include <stdio.h>
#include <assert.h>
#include <errno.h>
typedef uint16_t u16_t;
typedef uint32_t u32_t;
#define PCI_CR 4
#define OK 0
#define BAR 0x10
#define ORIGINAL 0xf0000000U
static unsigned n, fail, command_restored, bar_restored, probe_writes;
static int ignore_disable, ignore_bar_restore, ignore_command_restore;
static uint32_t bar;
static uint16_t command;
static int step(void) { return ++n==fail ? EIO : 0; }
static int _pci_attr_r16(int d,int reg,u16_t *value)
{
    assert(d==9&&reg==PCI_CR);
    if(step()) return EIO;
    *value=command; return 0;
}
static int _pci_attr_w16(int d,int reg,u16_t value)
{
    assert(d==9&&reg==PCI_CR&&(value==5||value==7));
    if(value==7) command_restored++;
    if(step()) return EIO;
    if((value==5&&!ignore_disable)||(value==7&&!ignore_command_restore))
        command=value;
    return 0;
}
static int _pci_attr_w32(int d,int reg,u32_t value)
{
    assert(d==9&&reg==BAR&&(value==UINT32_MAX||value==ORIGINAL));
    if(value==ORIGINAL) bar_restored++;
    else probe_writes++;
    if(step()) return EIO;
    if(value==UINT32_MAX) bar=0xfffff000U;
    else if(!ignore_bar_restore) bar=value;
    return 0;
}
static int _pci_attr_r32(int d,int reg,u32_t *value)
{
    assert(d==9&&reg==BAR);
    if(step()) return EIO;
    *value=bar; return 0;
}
''' + helper + r'''
static void init(void)
{
    n=bar_restored=command_restored=probe_writes=0;
    command=7; bar=ORIGINAL;
    ignore_disable=ignore_bar_restore=ignore_command_restore=0;
}
int main(void)
{
    uint32_t size=0;
    fail=0; init(); ignore_disable=1;
    assert(probe_bar_size(9,BAR,ORIGINAL,2,&size)==EIO);
    assert(!probe_writes && !bar_restored && command_restored==1);
    for(fail=0;fail<=9;fail++) {
        init();
        int r=probe_bar_size(9,BAR,ORIGINAL,2,&size);
        assert(r==(fail?EIO:0));
        if(!fail) assert(n==9&&bar_restored==1&&command_restored==1&&size==0xfffff000U);
        if(fail==1) assert(n==1&&!bar_restored&&!command_restored);
        if(fail==2||fail==3) assert(!probe_writes&&!bar_restored&&command_restored==1);
        if(fail==4||fail==5) assert(bar_restored==1&&command_restored==1);
        if(fail==6||fail==7) assert(bar_restored==1&&!command_restored&&command==5);
        if(fail==8||fail==9) assert(bar_restored==1&&command_restored==1);
    }
    fail=0; init(); ignore_disable=1;
    assert(probe_bar_size(9,BAR,ORIGINAL,2,&size)==EIO);
    assert(!probe_writes && !bar_restored && command_restored==1);
    init(); ignore_bar_restore=1;
    assert(probe_bar_size(9,BAR,ORIGINAL,2,&size)==EIO);
    assert(bar_restored==1 && !command_restored && command==5);
    init(); ignore_command_restore=1;
    assert(probe_bar_size(9,BAR,ORIGINAL,2,&size)==EIO);
    assert(bar_restored==1 && command_restored==1 && command==5);
    puts("PCI BAR probe checks device write acceptance before restoring decode");
    return 0;
}
'''
with tempfile.TemporaryDirectory() as d:
    c=Path(d)/"probe.c"
    exe=Path(d)/"probe"
    c.write_text(code)
    subprocess.run(["cc","-std=c99","-Wall","-Wextra","-Werror",str(c),"-o",str(exe)],check=True)
    subprocess.run([str(exe)],check=True)
