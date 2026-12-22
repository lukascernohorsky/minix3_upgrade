#!/usr/bin/env python3
"""Exercise the actual PCI BAR probe helper with failed config operations."""
from pathlib import Path
import re
import subprocess
import tempfile

root=Path(__file__).resolve().parents[1]
src=(root/"minix/drivers/bus/pci/pci.c").read_text()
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
static unsigned n, fail, command_restored, bar_restored;
static int step(void) { return ++n==fail ? EIO : 0; }
static int _pci_attr_r16(int d,int reg,u16_t *value)
{
    assert(d==9&&reg==PCI_CR);
    if (step()) return EIO;
    *value=7; return 0;
}
static int _pci_attr_w16(int d,int reg,u16_t value)
{
    assert(d==9&&reg==PCI_CR&&(value==5||value==7));
    if(value==7) command_restored++;
    return step();
}
static int _pci_attr_w32(int d,int reg,u32_t value)
{
    assert(d==9&&reg==BAR&&(value==UINT32_MAX||value==ORIGINAL));
    if(value==ORIGINAL) bar_restored++;
    return step();
}
static int _pci_attr_r32(int d,int reg,u32_t *value)
{
    assert(d==9&&reg==BAR);
    if(step()) return EIO;
    *value=0xfffff000U; return 0;
}
''' + helper + r'''
int main(void)
{
    uint32_t size=0;
    for(fail=0;fail<=6;fail++) {
        n=bar_restored=command_restored=0;
        int r=probe_bar_size(9,BAR,ORIGINAL,2,&size);
        assert(r==(fail?EIO:0));
        if(!fail) assert(n==6&&bar_restored==1&&command_restored==1&&size==0xfffff000U);
        if(fail==1) assert(n==1&&!bar_restored&&!command_restored);
        if(fail==2) assert(n==3&&!bar_restored&&command_restored==1);
        if(fail==3||fail==4) assert(bar_restored==1&&command_restored==1);
        if(fail==5) assert(bar_restored==1&&!command_restored);
        if(fail==6) assert(bar_restored==1&&command_restored==1);
    }
    puts("PCI BAR probe preserves original values and fails closed on restoration error");
    return 0;
}
'''
with tempfile.TemporaryDirectory() as d:
    c=Path(d)/"probe.c"
    exe=Path(d)/"probe"
    c.write_text(code)
    subprocess.run(["cc","-std=c99","-Wall","-Wextra","-Werror",str(c),"-o",str(exe)],check=True)
    subprocess.run([str(exe)],check=True)
