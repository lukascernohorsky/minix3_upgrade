#!/usr/bin/env python3
"""Ordinary plan, event ABI, and virtual QMP regression tests."""
import json
import socket
import threading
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


class ChunkedQMP(FakeQMP):
    """Ordinary stream peer with bounded, arbitrarily split receive chunks."""
    def __init__(self, chunks):
        super().__init__([])
        self.chunks = iter(chunks)
        self.pending = b""

    def recv(self, count):
        while not self.pending:
            self.pending = next(self.chunks, b"")
            if not self.pending:
                return b""
        chunk, self.pending = self.pending[:count], self.pending[count:]
        return chunk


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


    def test_qmp_stream_boundaries(self):
        # The QMP connection is a byte stream, not one JSON message per recv.
        # Exercise the actual transport shared by all three input profiles.
        from qa_virtio_mouse import qmp_mouse, qmp_tablet
        for send, value, request_id in (
            (qmp_key, "a", "fixture-key"),
            (qmp_mouse, 1, "fixture-mouse"),
            (qmp_tablet, 2, "fixture-tablet"),
        ):
            messages = [
                {"QMP": {}},
                {"event": "test-event"},
                {"return": {}, "id": "fixture-capabilities"},
                {"event": "test-event"},
                {"return": {}, "id": request_id},
            ]
            raw = b"".join(json.dumps(msg).encode() + b"\r\n" for msg in messages)
            # Complete frames can be coalesced, split at every byte or use
            # arbitrary intermediate chunk lengths (including CR/LF boundaries).
            for width in (1, 2, 7, 31, len(raw)):
                with self.subTest(profile=request_id, width=width):
                    fake = ChunkedQMP(raw[i:i + width] for i in range(0, len(raw), width))
                    with patch("socket.socket", return_value=fake):
                        send("private-qmp", value)
                    self.assertEqual([msg["id"] for msg in fake.requests],
                                     ["fixture-capabilities", request_id])

    def test_qmp_socketpair(self):
        # Real local sockets: no guest, filesystem socket or external service.
        # Only the connection factory is adapted to the preconnected pair.
        from qa_virtio_mouse import qmp_mouse, qmp_tablet
        for send, value, request_id in (
            (qmp_key, "b", "fixture-key"),
            (qmp_mouse, 2, "fixture-mouse"),
            (qmp_tablet, 1, "fixture-tablet"),
        ):
            with self.subTest(profile=request_id):
                client, peer = socket.socketpair()
                with client, peer:
                    peer.settimeout(2)
                    requests, errors = [], []

                    def transmit(*messages):
                        peer.sendall(b"".join(json.dumps(msg).encode() + b"\r\n"
                                              for msg in messages))

                    def serve():
                        try:
                            with peer.makefile("rb") as stream:
                                transmit({"QMP": {}})
                                requests.append(json.loads(stream.readline()))
                                transmit({"event": "test-event"},
                                         {"return": {}, "id": "fixture-capabilities"})
                                requests.append(json.loads(stream.readline()))
                                transmit({"event": "test-event"},
                                         {"return": {}, "id": request_id})
                        except Exception as exc:
                            errors.append(exc)

                    class ConnectedQMP:
                        def __enter__(self):
                            return self
                        def __exit__(self, *_):
                            client.close()
                        def connect(self, path):
                            if path != "private-qmp":
                                raise ValueError("unexpected local fixture identity")
                        def __getattr__(self, name):
                            return getattr(client, name)

                    thread = threading.Thread(target=serve, daemon=True)
                    thread.start()
                    try:
                        with patch("socket.socket", return_value=ConnectedQMP()):
                            send("private-qmp", value, timeout=2)
                    finally:
                        client.close()
                        thread.join(timeout=3)
                    self.assertFalse(thread.is_alive(), "local QMP peer did not finish")
                    self.assertEqual(errors, [])
                    self.assertEqual([msg["id"] for msg in requests],
                                     ["fixture-capabilities", request_id])


if __name__ == "__main__":
    unittest.main()
