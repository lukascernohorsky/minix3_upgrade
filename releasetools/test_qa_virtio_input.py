#!/usr/bin/env python3
"""Ordinary plan, event ABI, and virtual QMP regression tests."""
import json
import unittest
from unittest.mock import patch
from qa_virtio_input import EVENT, guest_plan, qmp_key, read_node, verify_events


class FakeQMP:
    def __init__(self, messages):
        self.messages = iter(messages)
        self.requests = []
    def __enter__(self):
        return self
    def __exit__(self, *_):
        return False
    def settimeout(self, seconds):
        assert seconds > 0
    def connect(self, path):
        assert path == "private-qmp"
    def recv(self, count):
        msg = next(self.messages, None)
        return b"" if msg is None else (json.dumps(msg).encode() + b"\n")
    def sendall(self, request):
        self.requests.append(json.loads(request))


class InputProbeTest(unittest.TestCase):
    def test_guest_plan(self):
        checks, inject, captures, nodes = guest_plan("uefi1234abcd")
        self.assertEqual(len(checks), 17)
        self.assertEqual(list(inject), [checks[5][1], checks[12][1]])
        self.assertEqual(list(captures), [checks[6][1], checks[13][1]])
        self.assertEqual(list(nodes), [checks[4][1], checks[11][1]])
        self.assertEqual(list(inject.values()), ["a", "b"])
        self.assertEqual(list(captures.values()), [(1,4),(2,5)])
        for command, marker, _ in checks:
            self.assertLessEqual(len(command.encode("ascii")), 240)
            self.assertTrue(command.endswith(" && echo " + marker))
        with self.assertRaises(ValueError):
            guest_plan("bad nonce")

    def test_node(self):
        self.assertEqual(read_node(["VIRTIO_KBD=2"]), 2)
        for lines in ([], ["VIRTIO_KBD=4"], ["VIRTIO_KBD=0","VIRTIO_KBD=1"]):
            with self.assertRaises(RuntimeError):
                read_node(lines)

    def test_records(self):
        expected = [(7,4,v,0,3,0,0) for v in (1,0)]
        def lines(events):
            raw = b"".join(EVENT.pack(*e) for e in events)
            return ["VIRTIO_KBD_BYTES", " ".join(f"{v:02x}" for v in raw)]
        verify_events(lines(expected),2,4)
        for field in range(7):
            bad = list(expected)
            entry = list(bad[0])
            entry[field] += 1
            bad[0] = tuple(entry)
            with self.assertRaises(RuntimeError):
                verify_events(lines(bad),2,4)
        for bad in (lines(expected[:1]), lines(expected+expected[0:1]), lines(expected)[1:]):
            with self.assertRaises(RuntimeError):
                verify_events(bad,2,4)

    def test_qmp(self):
        hello = {"QMP": {}}
        cap = {"return": {}, "id": "fixture-capabilities"}
        key = {"return": {}, "id": "fixture-key"}
        fake = FakeQMP([hello, {"event": "test-event"}, cap, key])
        with patch("socket.socket", return_value=fake):
            qmp_key("private-qmp","a")
        self.assertEqual(fake.requests, [
            {"execute":"qmp_capabilities", "id":"fixture-capabilities"},
            {"execute":"send-key","id":"fixture-key","arguments":{"keys":[{"type":"qcode","data":"a"}],"hold-time":50}}
        ])
        for messages, value in (([{}],"a"),([hello,{"error":{},"id":"fixture-capabilities"}],"a"),
                ([hello,cap,{"return":{},"id":"wrong"}],"a"),([],"x")):
            with patch("socket.socket",return_value=FakeQMP(messages)):
                with self.assertRaises((RuntimeError, ValueError)):
                    qmp_key("private-qmp",value)


if __name__ == "__main__":
    unittest.main()
