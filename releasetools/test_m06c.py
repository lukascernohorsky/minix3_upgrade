#!/usr/bin/env python3
"""Compile selected production code against deterministic host fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
src = (root / "minix/servers/pm/misc.c").read_text()

import re
header = (root / "sys/sys/reboot.h").read_text()
flags = '\n'.join(re.findall(r'^#define\s+RB_(?:HALT|POWERDOWN|NOSYNC)\s+.*$', header, re.M))
guard = re.search(r'if (\(.*abort_flag.*RB_POWERDOWN.*\)) \{', src)[1]
code = '#include <assert.h>\n' + flags + '''
static int notify(int abort_flag) { return ''' + guard + '''; }
int main(void) {
    assert(!notify(0));
    assert(!notify(RB_HALT));
    assert(!notify(RB_HALT | RB_NOSYNC));
    assert(!notify(RB_POWERDOWN & ~RB_HALT));
    assert(notify(RB_POWERDOWN));
    assert(notify(RB_POWERDOWN | RB_NOSYNC));
}
'''

with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "probe"
    subprocess.run(["cc", "-std=gnu99", "-Wall", "-Wextra", "-Werror",
                    "-O2", "-x", "c", "-", "-o", str(exe)],
                   input=code, text=True, check=True)
    subprocess.run([str(exe)], timeout=5, check=True)
print("m06c host fixtures passed")
