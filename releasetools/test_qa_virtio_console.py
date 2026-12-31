#!/usr/bin/env python3
"""Ordinary plan/receipt regression for the private console QEMU lane."""
import socket
import unittest
from qa_virtio_console import guest_plan, read_reply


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
