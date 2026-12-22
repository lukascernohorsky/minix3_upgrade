#!/usr/bin/env python3
"""Host fixture for exact BIOS profile arguments and guest checks."""
import ast
from pathlib import Path
import unittest
from minix_bios_profile import PROFILES, bios_profile_args, bios_profile_checks


class BIOSProfileTest(unittest.TestCase):
    def test_reference_unchanged(self):
        self.assertEqual(bios_profile_args("reference"), ["-m", "512"])
        self.assertEqual(bios_profile_checks("reference", "m12345678", True), [])

    def test_eee_nominal_ram_and_topology(self):
        for name, memory, threads in (("eee1000h-1g-up", 1024, 1),
                                      ("eee1000h-2g-up", 2048, 1),
                                      ("eee1000h-2g-ht", 2048, 2)):
            with self.subTest(profile=name):
                self.assertEqual(bios_profile_args(name), ["-m", str(memory), "-cpu", "n270", "-smp",
                                 f"{threads},sockets=1,cores=1,threads={threads}"])
                self.assertIn(f'= {threads} &&', bios_profile_checks(name, "m12345678")[0][0])
        with self.assertRaises(ValueError):
            bios_profile_args("unknown")

    def test_prebuilt_layout_is_not_legacy_install_layout(self):
        checks = bios_profile_checks("eee1000h-2g-ht", "m12345678", True)
        self.assertEqual(len(checks), 4)
        for p, path, check in zip(range(3), ("/", "/usr", "/home"), checks[1:]):
            self.assertIn(f"/dev/c0d0p{p} on {path} type mfs", check[0])
        self.assertEqual(len(bios_profile_checks("eee1000h-2g-ht", "m12345678", False)), 1)

    def test_harness_uses_profile_for_native_and_installed_boot(self):
        source = Path(__file__).with_name("test_minix_bios.py").read_text()
        tree = ast.parse(source)
        boot, = [n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name == "boot"]
        self.assertIn("*profile_args", ast.unparse(boot))
        self.assertIn("bios_profile_checks(bios_profile, nonce, label == 'hdd')", ast.unparse(boot))
        # The boot path still uses snapshot mode except for the disposable
        # install target, and direct kernel fallback remains diagnostic only.
        self.assertIn('[] if install else [\'-snapshot\']', ast.unparse(boot))
        self.assertIn('def direct_retry(status):', source)
        self.assertIn('not all(results[label]["login"]', source)


if __name__ == "__main__":
    unittest.main()
