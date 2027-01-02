#!/usr/bin/env python3
"""Host checks for MBR R/F scheduling and neighboring disk protection."""
import ast
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import textwrap
from types import SimpleNamespace
import unittest
from unittest.mock import Mock
from ci_acceptance import LANES, evaluate

ROOT = Path(__file__).resolve().parents[1]
HARNESS = ast.parse((ROOT / 'releasetools/test_minix_uefi.py').read_text())
WORKFLOW = (ROOT / '.github/workflows/minix-e2e.yml').read_text()


def execute(nodes, scope):
    exec(compile(ast.Module(body=nodes, type_ignores=[]), '<reinstall fixture>', 'exec'), scope)


class ReinstallMatrixTests(unittest.TestCase):
    def test_workflow_selects_both_modes_and_distinct_artifacts(self):
        section = WORKFLOW.split('\n  mbr-reinstall:\n', 1)[1].split('\n  gpt-reinstall-r:', 1)[0]
        self.assertIn('mode: [R, F]', section)
        self.assertIn('fail-fast: false', section)
        self.assertIn('name: minix-mbr-reinstall-${{ matrix.mode }}-diagnostics', section)
        script = textwrap.dedent(section.split('        run: |\n', 1)[1].split('\n\n', 1)[0])
        # Execute the real workflow shell with a stand-in for the QEMU harness.
        prefix = 'python3() { printf "%s\\n" "$@"; }\n'
        for mode, flags in [('R', []), ('F', ['--full-reinstall', '--disk-slot', '1'])]:
            env = dict(os.environ, REINSTALL_MODE=mode, RUNNER_TEMP='/fixture')
            result = subprocess.run(['bash', '-eu', '-c', prefix + script],
                                    env=env, text=True, capture_output=True, check=True)
            self.assertEqual(result.stdout.splitlines(), [
                'releasetools/test_minix_uefi.py', '--reinstall', *flags,
                'minix_x86_usb.img', '/usr/share/OVMF/OVMF_CODE_4M.fd',
                '/usr/share/OVMF/OVMF_VARS_4M.fd', f'/fixture/minix-results/mbr-reinstall-{mode}'])
        result = subprocess.run(['bash', '-eu', '-c', prefix + script],
                                env=dict(os.environ, REINSTALL_MODE='invalid', RUNNER_TEMP='/fixture'))
        self.assertEqual(result.returncode, 2)
        # Acceptance moved out of the workflow into the real evaluator.
        # Check both the wiring and the behavior rather than its old text.
        acceptance = WORKFLOW.split('\n  acceptance:\n', 1)[1].split('\n  publish:', 1)[0]
        self.assertIn('mbr-reinstall', acceptance.split('needs: [', 1)[1].split(']', 1)[0].split(', '))
        self.assertIn('run: python3 releasetools/ci_acceptance.py', acceptance)
        self.assertEqual(LANES['mbr'], ['mbr-reinstall'])
        outputs = dict.fromkeys(LANES, 'false')
        outputs['mbr'] = 'true'
        # Network qualification is an independent selection output,
        # not a separate job in LANES.
        outputs['virtio_network'] = 'false'
        outputs["virtio_devices"] = "false"
        outputs["virtio_matrix"] = json.dumps([
            {"transport": transport, "scope": "network"}
            for transport in ("legacy", "modern")])
        jobs = {'build': {'result': 'success', 'outputs': outputs},
                'mbr-reinstall': {'result': 'success'}}
        required, errors = evaluate(jobs, 'false')
        self.assertEqual(required, {'build', 'mbr-reinstall'})
        self.assertEqual(errors, [])
        for result in ('failure', 'skipped', 'cancelled'):
            with self.subTest(result=result):
                jobs['mbr-reinstall']['result'] = result
                self.assertIn('Required job did not succeed: mbr-reinstall',
                              evaluate(jobs, 'false')[1])

    def test_secondary_install_and_initial_boot_use_same_slot(self):
        setup, = [node for node in HARNESS.body if isinstance(node, ast.If)
                  and ast.unparse(node.test) == 'args.reinstall'
                  and 'run_guest' in ast.unparse(node)]
        with tempfile.TemporaryDirectory() as tmp:
            scope = {'args': SimpleNamespace(reinstall=True, usb_install=False, reject=None, runtime_check=None,
                                             keep_cd=None, ahci=False, storage_only=False,
                                             upgrade_from=None, disk_slot=1),
                     'parser': Mock(), 'tempfile': tempfile, 'Path': Path,
                     'variables': Path(tmp, 'vars.fd'), 'image': Path('usb.img'),
                     'shutil': __import__('shutil'), 'run_guest': Mock(),
                     'boot_disk': Mock(), 'efi_identity': Mock(return_value=('metadata', 'esp'))}
            scope['variables'].write_bytes(b'vars')
            try:
                execute([setup], scope)
                scope['parser'].error.assert_not_called()
                scope['run_guest'].assert_called_once_with('first', '--usb-install', '--install-to',
                                                            str(scope['target']), '--disk-slot', '1', 'usb.img')
                scope['boot_disk'].assert_called_once_with('before', 1)
                self.assertEqual(scope['args'].install_to, scope['target'])
                self.assertEqual(scope['target'].stat().st_size, 4 * 1024**3)
            finally:
                if 'work' in scope:
                    scope['work'].cleanup()

    def test_neighbor_write_is_not_hidden_by_snapshot_and_fails(self):
        make, = [node for node in HARNESS.body if isinstance(node, ast.If)
                 and ast.unparse(node.test) == 'slot' and 'spare_before' in ast.unparse(node)]
        check, = [node for node in HARNESS.body if isinstance(node, ast.If)
                  and ast.unparse(node.test) == 'spare is not None']
        digest, = [node for node in HARNESS.body if isinstance(node, ast.FunctionDef)
                   and node.name == 'disk_sha256']
        for changed in (False, True):
            with self.subTest(changed=changed), tempfile.TemporaryDirectory() as tmp:
                scope = {'slot': 1, 'logdir': Path(tmp), 'args': SimpleNamespace(ahci=True, usb_install=False),
                         'medium_args': [], 'hashlib': hashlib, 'status': {'login': True}}
                execute([digest, make], scope)
                self.assertEqual(scope['spare'].stat().st_size, 16 * 1024**2)
                self.assertTrue(any('id=spare,cache=writethrough' in x for x in scope['medium_args']))
                self.assertFalse(any('snapshot=on' in x for x in scope['medium_args']))
                if changed:
                    with scope['spare'].open('r+b') as disk:
                        disk.seek(15 * 1024**2)  # unrelated sector outside canary/MBR
                        disk.write(b'bad write')
                execute([check], scope)
                self.assertEqual(scope['status']['spare_unchanged'], not changed)
                self.assertEqual(scope['status']['login'], not changed)
                if changed:
                    self.assertIn('Unrelated raw disk', scope['status']['reason'])


if __name__ == '__main__':
    unittest.main()
