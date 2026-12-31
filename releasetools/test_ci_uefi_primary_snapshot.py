#!/usr/bin/env python3
"""Exercise real sparse transport and integrity checks, without a guest."""
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).with_name("ci_uefi_primary_snapshot.sh")
SIZE = 4 * 1024**3


class Snapshot(unittest.TestCase):
    def run_script(self, *args, ok=True):
        proc = subprocess.run(["bash", str(SCRIPT), *map(str, args)],
                              capture_output=True, text=True, timeout=180)
        if ok:
            self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        else:
            self.assertNotEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        return proc

    def test_exact_sparse_transfer_and_rejection_controls(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            image = root / "target.img"
            with image.open("wb") as fd:
                fd.truncate(SIZE)
                fd.write(b"minx")
                fd.seek(SIZE - 4)
                fd.write(b"last")
            artifact = root / "artifact"
            self.run_script("pack", image, artifact)
            self.assertLess((artifact / "snapshot.tar.gz").stat().st_size, 1024**2)
            self.run_script("pack", image, artifact, ok=False)
            destination = root / "consumer"
            self.run_script("restore", artifact, destination)
            restored = destination / image.name
            self.assertEqual(restored.stat().st_size, SIZE)
            with restored.open("rb") as fd:
                self.assertEqual(fd.read(4), b"minx")
                fd.seek(SIZE - 4)
                self.assertEqual(fd.read(4), b"last")
            self.run_script("restore", artifact, destination, ok=False)
            # A modified consumer cannot pass the post-test verification;
            # it does not modify the producer disk.
            with restored.open("r+b") as fd:
                fd.write(b"oops")
            self.run_script("verify", destination, ok=False)
            with image.open("rb") as fd:
                self.assertEqual(fd.read(4), b"minx")
            # Refuse wrong-size sources and bad or incomplete transport
            # ledgers before publishing an image in a consumer directory.
            wrong = root / "wrong"
            wrong.mkdir()
            (wrong / "target.img").write_bytes(b"tiny")
            self.run_script("pack", wrong / "target.img", root / "bad-pack", ok=False)
            ledger = artifact / "SHA256SUMS"
            original = ledger.read_bytes()
            ledger.write_bytes(original + original)
            self.run_script("restore", artifact, root / "duplicate", ok=False)
            self.assertFalse((root / "duplicate").exists())
            ledger.write_bytes(original)
            archive = artifact / "snapshot.tar.gz"
            with archive.open("ab") as fd:
                fd.write(b"corrupt")
            self.run_script("restore", artifact, root / "corrupt", ok=False)
            self.assertFalse((root / "corrupt").exists())


if __name__ == "__main__":
    unittest.main()
