#!/usr/bin/env python3
"""Exercise the actual six PCI IPC handler bodies with mock backend errors."""
from pathlib import Path
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/drivers/bus/pci/main.c").read_text()
names = ["reply", "do_ids", "do_dev_name", "do_slot_name"] + [f"do_attr_{d}{w}" for d in ("r", "w") for w in (8, 16, 32)]
preamble = r'''
#include <stdint.h>
#include <assert.h>
#include <stdio.h>
#include <errno.h>
#include <string.h>
typedef uint8_t u8_t;
typedef uint16_t u16_t;
typedef uint32_t u32_t;
typedef int cp_grant_id_t;
typedef uintptr_t vir_bytes;
typedef struct { int m_source,m_type,m2_i1,m2_i2;
 uint32_t m2_l1; int m1_i1,m1_i2,m1_i3,m7_i1,m7_i2,m7_i3,m7_i4; } message;
#define OK 0
static int failure, sends, calls, expect_zero, copies, copied;
static uint32_t result;
static int ipc_send(int to, message *m)
{
    assert(to==17);
    assert(m->m_type==failure);
    if (expect_zero) {
        assert(!m->m_source && !m->m2_i1 && !m->m2_i2 && !m->m2_l1 &&
            !m->m1_i1 && !m->m1_i2 && !m->m1_i3 &&
            !m->m7_i1 && !m->m7_i2 && !m->m7_i3 && !m->m7_i4);
    }
    sends++;
    return 0;
}
static int _pci_ids(int devind,u16_t *vid,u16_t *did)
{
    assert(devind==9);
    if (!failure) { *vid=0x8086; *did=0x27cc; }
    return failure;
}
static const char *_pci_dev_name(u16_t vid,u16_t did)
{
    assert(vid==0x8086 && did==0x27cc);
    return "usb";
}
static int _pci_slot_name(int devind,char **name)
{
    static char slot[]="slot";
    assert(devind==9); *name=slot; return failure;
}
static int sys_safecopyto(int endpt,int grant,int off,vir_bytes src,int len)
{
    assert(endpt==17 && grant==42 && !off && src && len>0);
    copies++; copied=len; return failure;
}
'''
for w in (8, 16, 32):
    preamble += f'''
static int _pci_attr_r{w}(int d,int p,u{w}_t *v)
{{
    calls++; assert(d==9 && p==4);
    if (!failure) *v=(u{w}_t)result;
    return failure;
}}
static int _pci_attr_w{w}(int d,int p,u{w}_t v)
{{
    calls++; assert(d==9 && p==4 && v==(u{w}_t)result);
    return failure;
}}
'''
handlers = []
for name in names:
    match = re.search(r"static void\s+" + name + r"\(message \*mp(?:, int result)?\)\s*\{", src)
    assert match, name
    start, i, depth = match.start(), match.end(), 1
    while depth:
        depth += (src[i] == "{") - (src[i] == "}")
        i += 1
    handlers.append(src[start:i])
main = """
int main(void)
{
    message m={0}; m.m_source=17; m.m2_i1=9; m.m2_i2=4;
    result=0x89abcdef;
"""
for w in (8, 16, 32):
    main += f"""
    failure=0; do_attr_r{w}(&m); assert(m.m2_l1==(u{w}_t)result);
    failure=EIO; do_attr_r{w}(&m); assert(m.m2_l1==(u{w}_t)-1);
    m.m2_l1=result; failure=0; do_attr_w{w}(&m);
    m.m2_l1=result; failure=EINVAL; do_attr_w{w}(&m);
"""
main += """
    assert(calls==12 && sends==12);
    failure=0; m.m1_i1=9; do_ids(&m); assert(m.m1_i1==0x8086 && m.m1_i2==0x27cc);
    failure=EINVAL; m.m1_i1=9; do_ids(&m); assert(m.m1_i1==0xffff && m.m1_i2==0xffff);
    expect_zero=1; m.m7_i1=0x8086; m.m7_i2=0x27cc; m.m7_i4=42; m.m7_i3=-1;
    do_dev_name(&m); assert(!copies);
    m.m1_i1=9; m.m1_i2=0; m.m1_i3=42;
    do_slot_name(&m); assert(!copies);
    expect_zero=0; failure=0; m.m7_i3=2;
    do_dev_name(&m); assert(copies==1 && copied==2);
    m.m1_i2=100; do_slot_name(&m); assert(copies==2 && copied==5);
    puts("PCI read/write IPC results, IDs, zero reply and bounded name copies passed");
    return 0;
}
"""
with tempfile.TemporaryDirectory() as d:
    code = Path(d) / "fixture.c"
    exe = Path(d) / "fixture"
    code.write_text(preamble + "\n".join(handlers) + main)
    subprocess.run(["cc", "-std=c99", "-Wall", "-Wextra", "-Werror",
                    str(code), "-o", str(exe)], check=True)
    subprocess.run([str(exe)], check=True)
