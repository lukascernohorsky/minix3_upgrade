#!/usr/bin/env python3
"""Regression for the real release checksum recipe and makesums shell code.

Use actual SHA512/MD5 bytes, with GNU host hash tools emulating nbcksum's
tagged output. No full release build or fake success from the hash producer.
"""
import hashlib
import pathlib
import shlex
import shutil
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
BASE = ["minix-base", "minix-comp", "minix-games", "minix-kernel",
        "minix-man", "minix-tests", "tests"]


class ReleaseChecksumTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = pathlib.Path(tmp.name)
        self.release = self.tmp / "release"
        self.sets = self.release / "i386/binary/sets"
        self.sets.mkdir(parents=True)
        self.cwd = self.tmp / "cwd"
        self.cwd.mkdir()
        scriptdir = self.tmp / "scripts"
        scriptdir.mkdir()
        self.makesums = scriptdir / "makesums"
        shutil.copyfile(ROOT / "distrib/sets/makesums", self.makesums)
        # sets.subr normally obtains build variables from nbmake; these are
        # the only variables used by makesums' checksum generation path.
        (scriptdir / "sets.subr").write_text('FIND=find\nCKSUM="${CKSUM:-cksum}"\n')
        self.cksum = self.tmp / "nbcksum"
        self.cksum.write_text(
            '#!/bin/sh\nset -eu\ntest "$1" = -a\nalg=$2\nshift 2\n'
            'case "$alg" in\n md5) exec md5sum --tag "$@";;\n'
            ' sha512) exec sha512sum --tag "$@";;\n *) exit 2;;\nesac\n')
        self.cksum.chmod(0o755)
        for stem in BASE:
            (self.sets / (stem + ".tgz")).write_bytes((stem + "\n").encode())
        self.run_makesums(self.sets, *(stem + ".tgz" for stem in BASE), check=True)

    def invoke(self, script, check=False, cksum=None):
        return subprocess.run(["sh", "-ec", script], cwd=self.cwd,
                              env={"PATH": "/usr/bin:/bin", "LC_ALL": "C",
                                   "CKSUM": str(cksum or self.cksum)},
                              capture_output=True, text=True, check=check)

    def run_makesums(self, target, *names, append=False, check=False, cksum=None):
        args = ["sh", str(self.makesums)]
        if append:
            args.append("-A")
        args += ["-t", str(target), *names]
        return self.invoke(shlex.join(args), check=check, cksum=cksum)

    def release_recipe(self, kernels="", extra=""):
        # Execute the actual Makefile's post-distribution shell commands.
        # The distributution set creation itself was done in setUp. Expand
        # only the known bmake variables, refusing unknown placeholders.
        src = (ROOT / "etc/Makefile").read_text()
        body = src.split("release snapshot: ", 1)[1].split("\n\n", 1)[0].splitlines()
        self.assertIn("distrib/sets sets", body[1])
        cmd = "\n".join(line[1:] for line in body[2:] if line.startswith("\t"))
        for old, new in (
                ("${KERNEL_SETS:@.SETS.@kern-${.SETS.}.tgz@}",
                 " ".join("kern-"+name+".tgz" for name in kernels.split())),
                ("${KERNEL_SETS}", kernels), ("${EXTRA_KERNELS}", extra),
                ("${MAKESUMS}", shlex.join(["sh", str(self.makesums)])),
                ("${RELEASEDIR}", str(self.release)), ("${RELEASEMACHINEDIR}", "i386")):
            cmd = cmd.replace(old, new)
        self.assertNotIn("${", cmd)
        return self.invoke(cmd)

    def assert_manifest(self, directory, digest, names):
        contents = (directory / digest.upper()).read_text().splitlines()
        expected = [f"{digest.upper()} ({name}) = " +
                    hashlib.new(digest, (directory / name).read_bytes()).hexdigest()
                    for name in names]
        self.assertEqual(sorted(contents), sorted(expected))

    def test_old_empty_append_duplicates_every_set(self):
        # Reproduce CI #98: -A without file operands expands to all *.tgz.
        self.run_makesums(self.sets, append=True, check=True)
        self.assertEqual(len((self.sets / "SHA512").read_text().splitlines()), 2*len(BASE))

    def test_minix_empty_kernel_lists_do_not_append(self):
        result = self.release_recipe()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assert_manifest(self.sets, "sha512", [s+".tgz" for s in BASE])
        self.assert_manifest(self.sets, "md5", [s+".tgz" for s in BASE])
        self.assertFalse((self.release / "i386/binary/kernel").exists())

    def test_explicit_external_kernel_is_added_once(self):
        (self.sets / "kern-GENERIC.tgz").write_bytes(b"kernel set")
        kernel = self.release / "i386/binary/kernel"
        kernel.mkdir()
        (kernel / "netbsd-GENERIC.gz").write_bytes(b"standalone kernel")
        result = self.release_recipe(kernels="GENERIC")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assert_manifest(self.sets, "sha512", [s+".tgz" for s in BASE]+["kern-GENERIC.tgz"])
        self.assert_manifest(kernel, "sha512", ["netbsd-GENERIC.gz"])

    def test_extra_kernel_only_does_not_duplicate_base_sets(self):
        kernel = self.release / "i386/binary/kernel"
        kernel.mkdir()
        (kernel / "netbsd-INSTALL.gz").write_bytes(b"installer kernel")
        result = self.release_recipe(extra="INSTALL")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assert_manifest(self.sets, "sha512", [s+".tgz" for s in BASE])
        self.assert_manifest(kernel, "sha512", ["netbsd-INSTALL.gz"])

    def test_missing_expected_kernel_directory_fails(self):
        result = self.release_recipe(extra="INSTALL")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.cwd/"SHA512").exists())

    def test_md5_producer_error_is_not_hidden_by_sha512(self):
        broken = self.tmp / "broken-cksum"
        broken.write_text('#!/bin/sh\nif [ "$2" = md5 ]; then exit 7; fi\n'
                          'shift 2; exec sha512sum --tag "$@"\n')
        broken.chmod(0o755)
        result = self.run_makesums(self.sets, "minix-base.tgz", cksum=broken)
        self.assertNotEqual(result.returncode, 0)


if __name__ == "__main__":
    unittest.main()
