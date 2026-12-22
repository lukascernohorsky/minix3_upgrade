"""Host checks of probe framing and SEF callback/request gate (not real RS)."""
import ast
import os
from pathlib import Path
import shlex
import subprocess
import tempfile
import unittest

from minix_rs_crash_probe import rs_crash_probe


NONCE = "uefi12345678"
SEF_HEADER = r'''#include <unistd.h>
#include <stdlib.h>
#include <string.h>
#define SEF_INIT_FRESH 1
#define SEF_INIT_RESTART 2
#define OK 0
typedef struct {int unused;} sef_init_info_t;
static int (*fresh_cb)(int, sef_init_info_t *);
static int (*restart_cb)(int, sef_init_info_t *);
static void sef_setcb_init_fresh(int (*cb)(int, sef_init_info_t *)) { fresh_cb=cb; }
static void sef_setcb_init_restart(int (*cb)(int, sef_init_info_t *)) { restart_cb=cb; }
static void sef_startup(void) {
    const char *mode = getenv("QA_INIT");
    sef_init_info_t info = {0};
    if (!mode) exit(92);
    if (!strcmp(mode, "restart")) {
        if (restart_cb(SEF_INIT_RESTART, &info)) exit(92);
    } else if (fresh_cb(SEF_INIT_FRESH, &info)) exit(92);
}
static void sef_exit(int status) { _exit(status); }
static unsigned fixture_sleep(unsigned secs) { (void)secs; usleep(10000); return 0; }
#define sleep fixture_sleep
'''

# This simulates the RS lifecycle, on host processes belonging solely to
# the fixture. The guest service's actual C and shell code are unchanged.
SUPERVISOR = r'''import os
from pathlib import Path
import signal
import subprocess
import sys
import time
root = Path(os.environ["QA_TEST_ROOT"])
child = None
stopping = False

def stop(signum, frame):
    global stopping
    stopping = True
    if child is not None and child.poll() is None:
        child.terminate()

signal.signal(signal.SIGTERM, stop)
(root / "supervisor").write_text(str(os.getpid()))
program, path = sys.argv[1:]
mode = os.environ["QA_TEST_MODE"]
try:
    for generation in ("fresh", "restart"):
        if generation == "restart" and mode == "no-restart":
            break
        if stopping:
            break
        init = "fresh" if mode == "wrong-restart" else generation
        child = subprocess.Popen([program, path], env={**os.environ, "QA_INIT": init})
        rc = child.wait()
        if rc != 42 or stopping:
            break
    while not stopping:
        time.sleep(.02)
finally:
    (root / "supervisor").unlink(missing_ok=True)
'''
SERVICE = r'''import os
from pathlib import Path
import signal
import subprocess
import sys
import time
root = Path(os.environ["QA_TEST_ROOT"])
args = sys.argv[1:]
with (root / "calls").open("a") as f:
    print(" ".join(args), file=f)
if args[0] == "up":
    assert len(args) == 8 and args[2] == "-label" and args[4] == "-config" and args[6] == "-args"
    with (root / "supervisor.log").open("w") as log:
        subprocess.Popen([sys.executable, str(root / "supervisor.py"), args[1], args[7]],
                         stdout=log, stderr=log, start_new_session=True)
    for _ in range(100):
        if (root / "supervisor").exists(): sys.exit(0)
        time.sleep(.01)
    sys.exit(3)
assert args[0] == "down" and len(args) == 2
p = root / "supervisor"
if p.exists():
    os.kill(int(p.read_text()), signal.SIGTERM)
    for _ in range(200):
        if not p.exists(): break
        time.sleep(.01)
    if p.exists(): sys.exit(4)
sys.exit(1 if os.environ["QA_TEST_MODE"] == "cleanup-fail" else 0)
'''


class CrashProbeTests(unittest.TestCase):
    def test_exact_framing(self):
        probe = rs_crash_probe(NONCE)
        self.assertNotIn("\n", probe)
        tree = ast.parse(Path(__file__).with_name("test_minix_uefi.py").read_text())
        nodes = [node for node in tree.body if
                 isinstance(node, ast.FunctionDef) and node.name == "runtime_probe_checks"
                 or isinstance(node, ast.Assign) and ast.unparse(node.targets[0]) == "CONSOLE_COMMAND_MAX"]
        scope = {"shlex": shlex}
        exec(compile(ast.Module(body=nodes, type_ignores=[]), "<framing>", "exec"), scope)
        checks = scope["runtime_probe_checks"](probe, NONCE, None)
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp, "probe")
            self.assertGreater(len(checks), 2)
            for command, label, _ in checks[:-1]:
                self.assertLessEqual(len(command.encode("ascii")), 240)
                self.assertNotIn("\n", command)
                result = subprocess.run(["sh", "-c", command.replace(f"/tmp/{NONCE}-probe", str(out))],
                                        capture_output=True, text=True, timeout=5)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(label, result.stdout)
            self.assertEqual(out.read_text(), probe)
            self.assertLessEqual(len(checks[-1][0].encode("ascii")), 240)
        with self.assertRaises(ValueError):
            rs_crash_probe("unsafe label")

    def test_actual_service_source_with_simulated_rs(self):
        for mode, ok in (("success", True), ("no-restart", False),
                         ("wrong-restart", False), ("cleanup-fail", False)):
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                (root / "minix").mkdir()
                (root / "minix/drivers.h").write_text(SEF_HEADER)
                (root / "supervisor.py").write_text(SUPERVISOR)
                fixtures = {
                    "cc": '#!/bin/sh\nif test "$*" = "-static qarsgone.c -o qarsgone"; then '
                          'exec /usr/bin/cc -std=gnu99 -Wall -Wextra -Werror qarsgone.c -o qarsgone; fi\n'
                          'test "$1" = -static && test "$2" = -D_MINIX_SYSTEM=1 && test "$3" = -fno-builtin && test "$5" = -lsys || exit 1\n'
                          'exec /usr/bin/cc -std=gnu99 -Wall -Wextra -Werror -I "$QA_TEST_ROOT" "$4" "$6" "$7"\n',
                    "minix-service": "#!/usr/bin/env python3\n" + SERVICE,
                    "chown": '#!/bin/sh\ntest "$1" = service && test "$2" = state\n',
                    "sleep": '#!/bin/sh\nexec /bin/sleep .025\n',
                }
                for name, script in fixtures.items():
                    p = root / name
                    p.write_text(script)
                    p.chmod(0o755)
                probe = rs_crash_probe(NONCE).replace(f"/tmp/{NONCE}-rs", str(root / "guest"))
                env = {**os.environ, "PATH": f"{tmp}:{os.environ['PATH']}",
                       "QA_TEST_ROOT": tmp, "QA_TEST_MODE": mode}
                result = subprocess.run(["sh", "-c", probe], env=env,
                                        capture_output=True, text=True, timeout=12)
                detail = result.stdout + result.stderr
                self.assertEqual(result.returncode == 0, ok, detail)
                self.assertEqual("MINIX_RS_CRASH_RECOVERY_OK" in result.stdout, ok)
                self.assertFalse((root / "supervisor").exists(), detail)
                self.assertEqual((root / "guest").exists(), mode == "cleanup-fail", detail)
                calls = (root / "calls").read_text().splitlines()
                self.assertTrue(calls[0].startswith("up "), calls)
                self.assertTrue(all(call == "down qars12345678" for call in calls[1:]), calls)
                self.assertGreaterEqual(len(calls), 2)


if __name__ == "__main__":
    unittest.main()
