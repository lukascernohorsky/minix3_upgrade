#!/usr/bin/env python3
"""Independent private ordinary RGB scanout models."""
import re
import subprocess
import tempfile
import unittest
from unittest.mock import patch, mock_open
from pathlib import Path
from qa_virtio_gpu import guest_plan, verify_ppm, qualification, capture_scanout, capture_limit, RECEIPT


RED_BLUE = b"\xff\x00\x00\x00\x00\xff"
GREEN_YELLOW = b"\x00\xff\x00\xff\xff\x00"


def image(pair, width=1024, height=768):
    return f"P6\n{width} {height}\n255\n".encode() + pair * 512 + (pair[3:] + pair[:3]) * 512 + b"\x00" * ((width * height - 2048) * 3)


class GPUFixture(unittest.TestCase):
    nonce = "uefi1234abcd"

    def test_plan(self):
        plan, captures = guest_plan(self.nonce)
        self.assertEqual(len(plan), 25)
        self.assertEqual(len({m for _, m, _ in plan}), len(plan))
        self.assertEqual(list(captures.values()), [1, 2])
        self.assertTrue(all(c.endswith(" && echo " + m) and len(c.encode("ascii")) <= 240
                            for c, m, _ in plan))
        self.assertIn("mknod", plan[1][0])
        self.assertIn("c 19 0", plan[1][0])
        self.assertIn("! ( : < /dev/fb0 )", plan[0][0])
        self.assertEqual(sum("minix-service up" in c for c, _, _ in plan), 2)
        self.assertEqual(sum("cmp " in c for c, _, _ in plan), 4)
        self.assertEqual(sum("bs=4096 count=2" in c for c, _, _ in plan), 6)
        self.assertIn(r"\000\000\377\000\377\000\000\000", plan[3][0])
        self.assertIn(r"\000\377\000\000\000\377\377\000", plan[14][0])
        with self.assertRaises(ValueError):
            guest_plan("not-a-nonce")


    def test_guest_two_pixel_seed(self):
        plan, _ = guest_plan(self.nonce)
        expected = (b"\x00\x00\xff\x00\xff\x00\x00\x00",
                    b"\x00\xff\x00\x00\x00\xff\xff\x00")
        for index, reference in zip((3, 14), expected):
            command = plan[index][0]
            seed = re.search(r"printf ('[^']+')", command).group(1)
            for shell in ("sh", "bash"):
                result = subprocess.run([shell, "-c", "printf " + seed],
                                        capture_output=True, check=True)
                self.assertEqual(result.stdout, reference)
            self.assertEqual(len(reference * 1024), 8192)
        self.assertEqual(sum("-eq 8192" in c for c, _, _ in plan), 6)

    def test_offset_overwrite(self):
        plan, _ = guest_plan(self.nonce)
        for attempt, pair in enumerate((RED_BLUE, GREEN_YELLOW), 1):
            bgrx = b"".join(pair[i:i+3][::-1] + b"\x00" for i in (0, 3))
            with tempfile.TemporaryDirectory() as root:
                ref = Path(root) / "reference"
                dev = Path(root) / "framebuffer"
                original = bgrx * 1024
                ref.write_bytes(original)
                dev.write_bytes(original + b"\x00" * 4096)
                commands = [c for c, m, _ in plan
                            if any(m.endswith(f"-{attempt}-{label}") for label in
                                   ("phase", "overwrite", "reread", "recompare"))]
                self.assertEqual(len(commands), 4)
                result = subprocess.run(["sh", "-c", 'p="$1"; gdev="$2"; ' +
                                         " && ".join(commands), "fixture", str(ref), str(dev)],
                                        check=True, capture_output=True)
                self.assertEqual(len(result.stdout.splitlines()), 4)
                expected = bgrx * 512 + (bgrx[4:] + bgrx[:4]) * 512
                self.assertEqual(ref.read_bytes(), expected)
                self.assertEqual(Path(str(ref) + ".r").read_bytes(), expected)
                self.assertEqual(dev.read_bytes(), expected + b"\x00" * 4096)

    def test_scanout(self):
        red = image(RED_BLUE)
        green = image(GREEN_YELLOW)
        self.assertEqual(verify_ppm(red, 1), [1024, 768])
        self.assertEqual(verify_ppm(green, 2), [1024, 768])
        for bad in (green, red[:-1], red + b"\x00", red[:-1] + b"\x01",
                    red[:len(b"P6\n1024 768\n255\n") + 1024 * 3] +
                    b"\x01" + red[len(b"P6\n1024 768\n255\n") + 1024 * 3 + 1:],
                    red.replace(b"1024 768", b"9999 768"), red.replace(b"P6", b"P3")):
            with self.assertRaises(ValueError):
                verify_ppm(bad, 1)

    def test_fullhd(self):
        profile = "1920x1080"
        self.assertEqual(capture_limit(profile), 6220800 + 128)
        red = image(RED_BLUE, 1920, 1080)
        green = image(GREEN_YELLOW, 1920, 1080)
        self.assertEqual(len(red), len(b"P6\n1920 1080\n255\n") + 6220800)
        self.assertEqual(verify_ppm(red, 1, profile), [1920, 1080])
        self.assertEqual(verify_ppm(green, 2, profile), [1920, 1080])
        for bad in (green, red[:-1], red + b"\x00", red[:-1] + b"\x01",
                    red[:len(b"P6\n1920 1080\n255\n") + 1920 * 3] +
                    b"\x01" + red[len(b"P6\n1920 1080\n255\n") + 1920 * 3 + 1:],
                    image(RED_BLUE), red.replace(b"1920 1080", b"1080 1920"),
                    red.replace(b"1920 1080", b"1919 1080"), red + b"\x00" * 128):
            with self.assertRaises(ValueError):
                verify_ppm(bad, 1, profile)
        with self.assertRaises(ValueError):
            verify_ppm(red, 1)
        with self.assertRaises(ValueError):
            capture_limit("2048x2048")
        with patch("qa_virtio_gpu._qmp_fixture"), \
             patch.object(Path, "exists", return_value=False), \
             patch.object(Path, "is_symlink", return_value=False), \
             patch.object(Path, "open", mock_open(read_data=red)) as mocked:
            self.assertEqual(capture_scanout("/private/qmp", "/private/out", 1, profile), [1920, 1080])
            mocked.return_value.read.assert_called_once_with(6220800 + 129)

    def test_capture_request(self):
        raw = image(RED_BLUE)
        with patch("qa_virtio_gpu._qmp_fixture") as request, \
             patch.object(Path, "exists", return_value=False), \
             patch.object(Path, "is_symlink", return_value=False), \
             patch.object(Path, "open", mock_open(read_data=raw)):
            self.assertEqual(capture_scanout("/private/qmp", "/private/out", 1), [1024, 768])
            request.assert_called_once_with("/private/qmp", "screendump", "fixture-gpu",
                {"filename": "/private/out/virtio-gpu-1.ppm", "format": "ppm"}, 10)
        with patch.object(Path, "exists", return_value=True):
            with self.assertRaises(ValueError):
                capture_scanout("/private/qmp", "/private/out", 1)

    def test_receipt(self):
        plan, _ = guest_plan(self.nonce)
        completed = [c for c, _, _ in plan]
        line = "virtio_gpu: scanout 0 1024x768 BGRX ready\n"
        status = {"completed_checks": completed,
                  "virtio_gpu_captures": [{"attempt": 1, "size": [1024, 768]},
                                           {"attempt": 2, "size": [1024, 768]}]}
        self.assertEqual(qualification(status, line * 2, self.nonce), RECEIPT)
        for incomplete in ({**status, "completed_checks": completed[:-1]},
                           {**status, "completed_checks": completed[::-1]},
                           {**status, "completed_checks": completed + completed[:1]},
                           {**status, "virtio_gpu_captures": status["virtio_gpu_captures"][:1]}):
            with self.assertRaises(ValueError):
                qualification(incomplete, line * 2, self.nonce)
        with self.assertRaises(ValueError):
            qualification(status, line, self.nonce)
        with self.assertRaises(ValueError):
            qualification(status, line.replace("1024", "800") * 2, self.nonce)
        hd = {**status, "virtio_gpu_captures": [{"attempt": v, "size": [1920, 1080]} for v in (1, 2)]}
        hd_line = line.replace("1024x768", "1920x1080")
        self.assertEqual(qualification(hd, hd_line * 2, self.nonce, "1920x1080"), RECEIPT)
        with self.assertRaises(ValueError):
            qualification(status, line * 2, self.nonce, "1920x1080")
        with self.assertRaises(ValueError):
            qualification(hd, hd_line * 2, self.nonce)


if __name__ == "__main__":
    unittest.main()
