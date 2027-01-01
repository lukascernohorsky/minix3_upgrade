#!/usr/bin/env python3
"""Ordinary plan/receipt regression for the private console QEMU lane."""
import json
import pathlib
import re
import shlex
import shutil
import socket
import subprocess
import sys
import tempfile
import unittest
from qa_virtio_console import guest_plan, read_reply, RECEIPT


class FakeChannel:
    def __init__(self, chunks):
        self.chunks = iter(chunks)
    def settimeout(self, seconds):
        assert seconds > 0
    def recv(self, count):
        chunk = next(self.chunks, b"")
        if isinstance(chunk, Exception):
            raise chunk
        assert len(chunk) <= count
        return chunk


class ConsoleProbeTest(unittest.TestCase):
    def test_guest_plan(self):
        checks, ready, replies = guest_plan("uefi1234abcd")
        self.assertEqual(len(checks), 14)
        self.assertEqual(list(ready), [checks[4][1], checks[10][1]])
        self.assertEqual(list(replies), [checks[5][1], checks[11][1]])
        self.assertEqual([x[0] for x in replies.values()], [1, 2])
        for command, marker, _ in checks:
            self.assertLessEqual(len(command.encode("ascii")), 240)
            self.assertTrue(command.endswith(" && echo " + marker))
        with self.assertRaises(ValueError):
            guest_plan("bad nonce")

    def test_guest_adapter_pid_and_mode(self):
        command = guest_plan("uefi1234abcd")[0][2][0]
        # Require a simple asynchronous executable, no background group.
        self.assertIn('&& { /usr/bin/vconsole-tty /dev/vconsole', command)
        self.assertNotIn('(umask 077; exec', command)
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "pid"
            helper = pathlib.Path(tmp) / "adapter.py"
            helper.write_text("import os, signal, time, sys\n"
                              "signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))\n"
                              "print(os.getpid(), flush=True)\n"
                              "time.sleep(5)\n")
            plan = command.replace('/tmp/uefi1234abcd-vc-1', shlex.quote(str(path)))
            plan = plan.replace('/usr/bin/vconsole-tty /dev/vconsole',
                                shlex.quote(sys.executable) + ' ' + shlex.quote(str(helper)))
            check = ('umask 022; before=$(umask); ' + plan + '\n'
                     'test "$(umask)" = "$before" || exit 1\n'
                     'for n in 1 2 3 4 5; do test -s "$vcpath" && break; sleep 1; done\n'
                     'test "$(cat "$vcpath")" = "$vc_pid" || exit 2\n'
                     'kill "$vc_pid" && wait "$vc_pid"\n')
            for shell in ('sh', 'dash', 'bash'):
                executable = shutil.which(shell)
                if executable is None:
                    continue
                with self.subTest(shell=shell):
                    result = subprocess.run([executable, '-c', check], capture_output=True,
                                            text=True, timeout=8)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertEqual(path.stat().st_mode & 0o777, 0o600)
                    self.assertEqual(pathlib.Path(str(path) + '.err').stat().st_mode & 0o777, 0o600)
                    path.unlink()
                    pathlib.Path(str(path) + '.err').unlink()

    def test_exact_reply(self):
        for chunks in (
            [b"reply\n"],
            [b"input\r\nreply\r\n"],
            [b"in", b"put\nre", b"ply\n"],
        ):
            with self.subTest(chunks=chunks):
                read_reply(FakeChannel(chunks), b"input", b"reply")

    def test_real_private_socket(self):
        left, right = socket.socketpair()
        with left, right:
            right.sendall(b"input\r\nreply\r\n")
            read_reply(left, b"input", b"reply")

    def test_exact_workflow_guest_result_gate(self):
        # Exercise the actual CI receipt check, not a copied model of it.
        workflow = (pathlib.Path(__file__).resolve().parent.parent / ".github"
                    / "workflows"
                    / "minix-i386-virtio-console-qualification.yml")
        text = workflow.read_text(encoding="utf-8")
        matches = re.findall(r"^          python3 - .* <<'PY'\n(.*?)^          PY$",
                             text, re.MULTILINE | re.DOTALL)
        self.assertEqual(len(matches), 1)
        verifier = "\n".join(line[10:] for line in matches[0].splitlines())
        ordinary = {"login": True,
                    "virtio_console_roundtrips": [1, 2],
                    "virtio_console": RECEIPT}
        variants = [ordinary, dict(ordinary, login=False),
                    dict(ordinary, virtio_console_roundtrips=[1]),
                    dict(ordinary, virtio_console_roundtrips=[2, 1]),
                    dict(ordinary, virtio_console=""),
                    {}]
        with tempfile.TemporaryDirectory() as tmp:
            result = pathlib.Path(tmp) / "status.json"
            for index, value in enumerate(variants):
                with self.subTest(value=value):
                    result.write_text(json.dumps(value), encoding="utf-8")
                    check = subprocess.run(
                        [sys.executable, "-c", verifier, str(result)],
                        capture_output=True, text=True, timeout=5)
                    if index == 0:
                        self.assertEqual(check.returncode, 0, check.stderr)
                    else:
                        self.assertNotEqual(check.returncode, 0)
                        self.assertIn("Missing completed guest console qualification",
                                      check.stderr)

    def test_not_echo_or_partial_reply(self):
        for chunks in (
            [b"input\n"],
            [b"wrong\n"],
            [b"input\ninput\nreply\n"],
            [b"reply\ntrailing"],
            [b"reply"],
            [socket.timeout()],
            [b"x" * 1024] * 4,
        ):
            with self.subTest(chunks=chunks):
                with self.assertRaises(RuntimeError):
                    read_reply(FakeChannel(chunks), b"input", b"reply")
        with self.assertRaises(ValueError):
            read_reply(FakeChannel([]), b"same", b"same")


if __name__ == "__main__":
    unittest.main()
