#!/usr/bin/env python3
"""Exercise actual canonical admission code from console and PTY drivers."""
from pathlib import Path
import subprocess
import tempfile

root=Path(__file__).resolve().parents[1]
prefix=r'''
#include <assert.h>
#include <stdio.h>
#define ICANON 1
#define IN_EOT 256
#define buflen(a) (sizeof(a)/sizeof((a)[0]))
static struct tty {
    struct { unsigned c_lflag; } tty_termios;
    unsigned tty_eotct, tty_incount;
    unsigned tty_inbuf[256];
} tty;
static unsigned enqueue(unsigned ch) {
    struct tty *tp=&tty;
    unsigned ret=0;
    for (unsigned i=0;i<1;i++) {
'''
suffix=r'''
        ++tp->tty_incount;
        if(ch & IN_EOT) ++tp->tty_eotct;
        ret=1;
    }
    return ret;
}
int main(void) {
    tty.tty_termios.c_lflag=ICANON;
    for(unsigned i=0;i<255;i++) assert(enqueue('x'));
    for(unsigned i=0;i<50;i++) assert(!enqueue('y'));
    assert(tty.tty_incount==255 && tty.tty_eotct==0);
    assert(enqueue('\n'|IN_EOT));
    assert(tty.tty_eotct==1 && tty.tty_incount==256);
    tty.tty_incount=tty.tty_eotct=0;
    for(unsigned i=0;i<255;i++) assert(enqueue('x'));
    assert(enqueue(IN_EOT)); /* EOF also fits */
    tty.tty_incount=tty.tty_eotct=0; tty.tty_termios.c_lflag=0;
    for(unsigned i=0;i<256;i++) assert(enqueue('x'));
    assert(!enqueue('x')); /* retain raw-mode backpressure */
    tty.tty_termios.c_lflag=ICANON; tty.tty_incount=255; tty.tty_eotct=1;
    assert(enqueue('x')); /* existing complete line still drainable */
    puts("Canonical console input: newline/EOF capacity, raw mode, queued line: OK");
}
'''
for driver in ("tty", "pty"):
    src=(root / f"minix/drivers/tty/{driver}/tty.c").read_text()
    end=src.index("\n\tif (!(tp->tty_termios.c_lflag & ICANON)) {",src.index("/* Is there space in the input buffer? */"))
    start=src.index("\t/* In canonical mode reserve the last slot")
    assert start>=0
    with tempfile.TemporaryDirectory() as temp:
        c=Path(temp)/"test.c"; exe=Path(temp)/"test"
        c.write_text(prefix+src[start:end]+suffix)
        subprocess.run(["cc","-Wall","-Wextra","-Werror",str(c),"-o",str(exe)],check=True)
        subprocess.run([str(exe)],check=True)
