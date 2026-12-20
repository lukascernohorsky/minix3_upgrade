"""Host SEF stub. Real RS scheduling still requires a MINIX guest."""
from pathlib import Path
import subprocess
import tempfile
from check import check

src = Path(__file__).with_name("rsprobe.c").read_text()
stub = """
#include <stdio.h>
#include <stdlib.h>
#define SEF_INIT_FRESH 1
#define SEF_INIT_RESTART 2
#define OK 0
#define ANY 0
typedef int message, sef_init_info_t;
static int (*fresh)(int, int *), (*restart)(int, int *);
#define sef_setcb_init_fresh(f) fresh = f
#define sef_setcb_init_restart(f) restart = f
#define sef_self() 42
#define sef_exit(s) exit(s)
#define sef_receive(a,m) ((void)(m),exit(0))
static void startup(void) {
    if (getenv("PROBE_RESTART")) restart(SEF_INIT_RESTART, NULL);
    else fresh(SEF_INIT_FRESH, NULL);
}
#define sef_startup() startup()
"""
with tempfile.TemporaryDirectory() as tmp:
    exe = str(Path(tmp) / "probe")
    subprocess.run(["cc", "-Wall", "-Werror", "-x", "c", "-", "-o", exe],
                   input=stub + src[src.index("static int init_type;"):], text=True, check=True)
    first = subprocess.run([exe], env={}, capture_output=True, text=True, timeout=3)
    second = subprocess.run([exe], env={"PROBE_RESTART": "1"}, capture_output=True,
                            text=True, timeout=3)
    assert (first.returncode, second.returncode) == (1, 0)
    log = "RS_PROBE_BEGIN\n" + first.stdout + second.stdout + "RS_PROBE_DOWN_OK\n"
    check(log)
    for bad in (log + second.stdout, log.replace(second.stdout, ""), log[::-1],
                log.replace("RS_PROBE_DOWN_OK", "")):
        try:
            check(bad)
        except ValueError:
            continue
        raise AssertionError(bad)
print("SEF stub and RS transcript tests passed")
