#!/usr/bin/env python3
"""Ordinary relative mouse receipt and private QMP regression tests."""
import unittest
from unittest.mock import patch
from qa_virtio_mouse import (EVENT, VECTORS, WHEEL_VALUES, guest_plan, qmp_mouse, read_node, verify_events,
                            tablet_plan, tablet_node, tablet_events, qmp_tablet)
from test_qa_virtio_input import FakeQMP


class MouseProbeTest(unittest.TestCase):
    def test_guest_plan(self):
        checks, inject, captures, nodes = guest_plan("uefi1234abcd")
        self.assertEqual(len(checks), 17)
        self.assertEqual(list(inject), [checks[5][1], checks[12][1]])
        self.assertEqual(list(captures), [checks[6][1], checks[13][1]])
        self.assertEqual(list(nodes), [checks[4][1], checks[11][1]])
        self.assertEqual(list(inject.values()), [1, 2])
        for command, marker, _ in checks:
            self.assertLessEqual(len(command.encode("ascii")), 240)
            self.assertTrue(command.endswith(" && echo " + marker))
        self.assertIn('exec 3< "/dev/mouse$mouse"', checks[5][0])
        self.assertIn("count=5", checks[6][0])
        self.assertIn("-eq 100", checks[6][0])
        with self.assertRaises(ValueError):
            guest_plan("bad nonce")

    def test_node(self):
        self.assertEqual(read_node(["VIRTIO_MOUSE=2"]), 2)
        for lines in ([], ["VIRTIO_MOUSE=4"], ["VIRTIO_KBD=2"],
                      ["VIRTIO_MOUSE=0", "VIRTIO_MOUSE=1"]):
            with self.assertRaises(RuntimeError):
                read_node(lines)

    def test_records(self):
        for attempt, (x, y) in VECTORS.items():
            expected = [(1, 0x30, x, 4, 8, 0, 0), (1, 0x31, y, 4, 8, 0, 0),
                        (9, 1, 1, 0, 8, 0, 0), (9, 1, 0, 0, 8, 0, 0),
                        (1, 0x38, 1 if attempt == 1 else -1, 4, 8, 0, 0)]
            def lines(events):
                raw = b"".join(EVENT.pack(*e) for e in events)
                return ["VIRTIO_MOUSE_BYTES", " ".join(f"{v:02x}" for v in raw)]
            self.assertEqual(len(bytes.fromhex(lines(expected)[1])), 100)
            verify_events(lines(expected), 2, attempt)
            for field in range(7):
                bad = list(expected)
                entry = list(bad[0]); entry[field] += 1
                bad[0] = tuple(entry)
                with self.assertRaises(RuntimeError):
                    verify_events(lines(bad), 2, attempt)
            for bad in (lines(expected[:4]), lines(expected+expected[0:1]),
                        lines(expected[::-1]), lines(expected)[1:]):
                with self.assertRaises(RuntimeError):
                    verify_events(bad, 2, attempt)
            with self.assertRaises(RuntimeError):
                verify_events(lines(expected), 1, attempt)
            with self.assertRaises(RuntimeError):
                verify_events(lines(expected), 2, 3-attempt)
            for wheel_value in (0, -WHEEL_VALUES[attempt]):
                bad = list(expected)
                bad[-1] = (1, 0x38, wheel_value, 4, 8, 0, 0)
                with self.assertRaises(RuntimeError):
                    verify_events(lines(bad), 2, attempt)

    def test_qmp(self):
        hello = {"QMP": {}}
        cap = {"return": {}, "id": "fixture-capabilities"}
        done = {"return": {}, "id": "fixture-mouse"}
        for attempt, (x, y) in VECTORS.items():
            fake = FakeQMP([hello, {"event": "test-event"}, cap, done])
            with patch("socket.socket", return_value=fake):
                qmp_mouse("private-qmp", attempt)
            self.assertEqual(fake.requests, [
                {"execute": "qmp_capabilities", "id": "fixture-capabilities"},
                {"execute": "input-send-event", "id": "fixture-mouse", "arguments": {
                    "events": [{"type":"rel","data":{"axis":"x","value":x}},
                               {"type":"rel","data":{"axis":"y","value":y}},
                               {"type":"btn","data":{"button":"left","down":True}},
                               {"type":"btn","data":{"button":"left","down":False}},
                               {"type":"btn","data":{"button":"wheel-up" if attempt==1 else "wheel-down","down":True}},
                               {"type":"btn","data":{"button":"wheel-up" if attempt==1 else "wheel-down","down":False}}]}}])
        for messages, attempt in (([{}],1), ([hello, {"error":{},"id":"fixture-capabilities"}],1),
                                   ([hello,cap,{"return":{},"id":"wrong"}],2), ([],3), ([],True)):
            with patch("socket.socket", return_value=FakeQMP(messages)):
                with self.assertRaises((RuntimeError, ValueError)):
                    qmp_mouse("private-qmp", attempt)


class TabletProbeTest(unittest.TestCase):
    def test_tablet_plan(self):
        checks, inject, captures, nodes = tablet_plan("uefi1234abcd")
        self.assertEqual(len(checks), 17)
        self.assertEqual(list(inject), [checks[5][1], checks[12][1]])
        self.assertEqual(list(captures), [checks[6][1], checks[13][1]])
        self.assertEqual(list(nodes), [checks[4][1], checks[11][1]])
        self.assertEqual(list(inject.values()), [1, 2])
        for command, marker, _ in checks:
            self.assertLessEqual(len(command.encode("ascii")), 240)
            self.assertTrue(command.endswith(" && echo " + marker))
        self.assertIn('exec 3< "/dev/mouse$mouse"', checks[5][0])
        self.assertIn("count=4", checks[6][0])
        self.assertIn("-label viotablet", checks[3][0])
        self.assertIn("down viotablet", checks[8][0])
        self.assertTrue(all("-vtablet-" in marker for _,marker,_ in checks))
        with self.assertRaises(ValueError):
            tablet_plan("bad nonce")

    def test_node(self):
        self.assertEqual(tablet_node(["VIRTIO_TABLET=2"]), 2)
        for lines in ([], ["VIRTIO_TABLET=4"], ["VIRTIO_MOUSE=2"],
                      ["VIRTIO_TABLET=0", "VIRTIO_TABLET=1"]):
            with self.assertRaises(RuntimeError):
                tablet_node(lines)

    def test_records(self):
        for attempt, (x, y) in {1:(0,65535),2:(32768,16384)}.items():
            expected = [(1, 0x30, x, 0, 8, 0, 0), (1, 0x31, y, 0, 8, 0, 0),
                        (9, 1, 1, 0, 8, 0, 0), (9, 1, 0, 0, 8, 0, 0)]
            def lines(events):
                raw = b"".join(EVENT.pack(*e) for e in events)
                return ["VIRTIO_TABLET_BYTES", " ".join(f"{v:02x}" for v in raw)]
            self.assertEqual(len(bytes.fromhex(lines(expected)[1])), 80)
            tablet_events(lines(expected), 2, attempt)
            for field in range(7):
                bad = list(expected)
                entry = list(bad[0]); entry[field] += 1
                bad[0] = tuple(entry)
                with self.assertRaises(RuntimeError):
                    tablet_events(lines(bad), 2, attempt)
            for bad in (lines(expected[:3]), lines(expected+expected[0:1]),
                        lines(expected[::-1]), lines(expected)[1:]):
                with self.assertRaises(RuntimeError):
                    tablet_events(bad, 2, attempt)
            with self.assertRaises(RuntimeError):
                tablet_events(lines(expected), 1, attempt)
            with self.assertRaises(RuntimeError):
                tablet_events(lines(expected), 2, 3-attempt)

    def test_qmp(self):
        hello = {"QMP": {}}
        cap = {"return": {}, "id": "fixture-capabilities"}
        done = {"return": {}, "id": "fixture-tablet"}
        for attempt, (x, y) in {1:(0,32767),2:(16384,8192)}.items():
            fake = FakeQMP([hello, {"event": "test-event"}, cap, done])
            with patch("socket.socket", return_value=fake):
                qmp_tablet("private-qmp", attempt)
            self.assertEqual(fake.requests, [
                {"execute": "qmp_capabilities", "id": "fixture-capabilities"},
                {"execute": "input-send-event", "id": "fixture-tablet", "arguments": {
                    "events": [{"type":"abs","data":{"axis":"x","value":x}},
                               {"type":"abs","data":{"axis":"y","value":y}},
                               {"type":"btn","data":{"button":"left","down":True}},
                               {"type":"btn","data":{"button":"left","down":False}}]}}])
        for messages, attempt in (([{}],1), ([hello, {"error":{},"id":"fixture-capabilities"}],1),
                                   ([hello,cap,{"return":{},"id":"wrong"}],2), ([],3), ([],True)):
            with patch("socket.socket", return_value=FakeQMP(messages)):
                with self.assertRaises((RuntimeError, ValueError)):
                    qmp_tablet("private-qmp", attempt)


if __name__ == "__main__":
    unittest.main()
