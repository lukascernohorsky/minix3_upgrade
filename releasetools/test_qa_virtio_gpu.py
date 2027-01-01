#!/usr/bin/env python3
"""Independent private ordinary RGB scanout models."""
import unittest
from unittest.mock import patch, mock_open
from pathlib import Path
from qa_virtio_gpu import guest_plan, verify_ppm, qualification, capture_scanout, RECEIPT


def image(color, width=640, height=480):
    return f"P6\n{width} {height}\n255\n".encode() + color * 1024 + b"\x00" * ((width * height - 1024) * 3)


class GPUFixture(unittest.TestCase):
    nonce = "uefi1234abcd"

    def test_plan(self):
        plan, captures = guest_plan(self.nonce)
        self.assertEqual(len(plan), 17)
        self.assertEqual(len({m for _, m, _ in plan}), len(plan))
        self.assertEqual(list(captures.values()), [1, 2])
        self.assertTrue(all(c.endswith(" && echo " + m) and len(c.encode("ascii")) <= 240
                            for c, m, _ in plan))
        self.assertIn("mknod", plan[1][0])
        self.assertIn("c 19 0", plan[1][0])
        self.assertIn("! ( : < /dev/fb0 )", plan[0][0])
        self.assertEqual(sum("minix-service up" in c for c, _, _ in plan), 2)
        self.assertEqual(sum("cmp " in c for c, _, _ in plan), 2)
        self.assertEqual(sum("bs=4096 count=1" in c for c, _, _ in plan), 4)
        self.assertIn(r"\000\000\377\000", plan[3][0])
        self.assertIn(r"\000\377\000\000", plan[10][0])
        with self.assertRaises(ValueError):
            guest_plan("not-a-nonce")

    def test_scanout(self):
        red = image(b"\xff\x00\x00")
        green = image(b"\x00\xff\x00")
        self.assertEqual(verify_ppm(red, 1), [640, 480])
        self.assertEqual(verify_ppm(green, 2), [640, 480])
        for bad in (green, red[:-1], red + b"\x00", red[:-1] + b"\x01",
                    red.replace(b"640 480", b"9999 480"), red.replace(b"P6", b"P3")):
            with self.assertRaises(ValueError):
                verify_ppm(bad, 1)

    def test_capture_request(self):
        raw = image(b"\xff\x00\x00")
        with patch("qa_virtio_gpu._qmp_fixture") as request, \
             patch.object(Path, "exists", return_value=False), \
             patch.object(Path, "is_symlink", return_value=False), \
             patch.object(Path, "open", mock_open(read_data=raw)):
            self.assertEqual(capture_scanout("/private/qmp", "/private/out", 1), [640, 480])
            request.assert_called_once_with("/private/qmp", "screendump", "fixture-gpu",
                {"filename": "/private/out/virtio-gpu-1.ppm", "format": "ppm"}, 10)
        with patch.object(Path, "exists", return_value=True):
            with self.assertRaises(ValueError):
                capture_scanout("/private/qmp", "/private/out", 1)

    def test_receipt(self):
        plan, _ = guest_plan(self.nonce)
        completed = [c for c, _, _ in plan]
        line = "virtio_gpu: scanout 0 640x480 BGRX ready\n"
        status = {"completed_checks": completed,
                  "virtio_gpu_captures": [{"attempt": 1, "size": [640, 480]},
                                           {"attempt": 2, "size": [640, 480]}]}
        self.assertEqual(qualification(status, line * 2, self.nonce), RECEIPT)
        for incomplete in ({**status, "completed_checks": completed[:-1]},
                           {**status, "virtio_gpu_captures": status["virtio_gpu_captures"][:1]}):
            with self.assertRaises(ValueError):
                qualification(incomplete, line * 2, self.nonce)
        with self.assertRaises(ValueError):
            qualification(status, line, self.nonce)
        with self.assertRaises(ValueError):
            qualification(status, line.replace("640", "800") * 2, self.nonce)


if __name__ == "__main__":
    unittest.main()
