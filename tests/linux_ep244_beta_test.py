"""Contract checks for the protected Linux Beta launcher."""
import contextlib
import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

SOURCE = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('linux_beta', SOURCE/'runtime/linux-ep244-beta.py')
beta = importlib.util.module_from_spec(spec)
spec.loader.exec_module(beta)


class Reader:
    ORIGIN = '.coded-core244-published-origin.json'

    def __init__(self):
        self.offer = dict(channel='beta', source_commit='a'*40, version='test',
                          archive_sha256='b'*64, archive_size=12)
        self.downloads = []
        self.moves_after_extract = False

    def _status(self):
        return dict(self.offer)

    def channel_offer(self, status, channel):
        if channel != status['channel']:
            raise ValueError('wrong channel')
        return status

    def verified_download(self, *args):
        self.downloads.append(args)
        return self.offer

    def extract_install(self, candidate, offer):
        (candidate/'coded-miner').mkdir()
        (candidate/self.ORIGIN).write_text(json.dumps(offer))
        if self.moves_after_extract:
            self.offer = dict(offer, archive_sha256='c'*64)

    def open_public_package(self, _root):
        return self

    def verify(self):
        return True

    @staticmethod
    def read(path):
        return path.read_bytes()

    decode = staticmethod(json.loads)


class TestLinuxBeta(unittest.TestCase):
    def test_machine_identity_preflight_preserves_host_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            machine_id = Path(tmp)/'machine-id'
            with self.assertRaisesRegex(ValueError, 'machine ID is unreadable'):
                beta.require_machine_identity(machine_id)
            self.assertFalse(machine_id.exists())
            for value in ('', 'uninitialized\n', 'A'*32, 'f'*31, 'f'*33):
                with self.subTest(value=value):
                    machine_id.write_text(value)
                    with self.assertRaisesRegex(ValueError, 'machine ID is missing or invalid'):
                        beta.require_machine_identity(machine_id)
                    self.assertEqual(machine_id.read_text(), value)
            machine_id.write_text('0123456789abcdef'*2 + '\n')
            beta.require_machine_identity(machine_id)
            self.assertEqual(machine_id.read_text(), '0123456789abcdef'*2 + '\n')

    def test_provision_does_not_change_valid_existing_identity(self):
        with tempfile.TemporaryDirectory() as tmp:
            machine_id = Path(tmp)/'machine-id'
            machine_id.write_text('0123456789abcdef'*2 + '\n')
            with patch.object(beta.subprocess, 'run') as command:
                beta.provision_machine_identity(Path(tmp), None, machine_id)
            command.assert_not_called()
            self.assertEqual(machine_id.read_text(), '0123456789abcdef'*2 + '\n')

    def test_provision_refuses_existing_miner_state(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            state = home/'.coded-miner/public/cl1/ant-v3'
            state.mkdir(parents=True)
            head = state/'public-runtime-identity-v1.json'
            head.write_text('existing-state')
            machine_id = home/'machine-id'
            machine_id.write_text('')
            with patch.object(beta, 'private', side_effect=lambda path: path):
                with patch.object(beta.subprocess, 'run') as command:
                    with self.assertRaisesRegex(ValueError, 'existing miner state'):
                        beta.provision_machine_identity(home, None, machine_id)
            command.assert_not_called()
            self.assertEqual(head.read_text(), 'existing-state')
            self.assertEqual(machine_id.read_text(), '')

    def test_provision_does_not_replace_malformed_identity(self):
        with tempfile.TemporaryDirectory() as tmp:
            machine_id = Path(tmp)/'machine-id'
            machine_id.write_text('bad-existing-id')
            with patch.object(beta.subprocess, 'run') as command:
                with self.assertRaisesRegex(ValueError, 'operator review'):
                    beta.provision_machine_identity(Path(tmp), None, machine_id)
            command.assert_not_called()
            self.assertEqual(machine_id.read_text(), 'bad-existing-id')

    def test_setup_logs_warnings_quietly_and_reports_failure(self):
        allocate = tempfile.NamedTemporaryFile
        for code in (0, 7):
            with self.subTest(code=code), tempfile.TemporaryDirectory() as tmp:
                out, err = io.StringIO(), io.StringIO()
                command = ['/bin/sh', '-c', f'echo example-warning >&2; exit {code}']
                with patch.object(beta.tempfile, 'NamedTemporaryFile',
                                  side_effect=lambda **kw: allocate(dir=tmp, **kw)):
                    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                        if code:
                            with self.assertRaisesRegex(ValueError, 'full log'):
                                beta.setup_commands('fixture', [command])
                        else:
                            beta.setup_commands('fixture', [command])
                report, = Path(tmp).iterdir()
                self.assertIn('example-warning', report.read_text())
                self.assertNotIn('example-warning', out.getvalue())
                self.assertEqual('example-warning' in err.getvalue(), bool(code))

    def test_exact_backend_arguments(self):
        with patch.object(beta.os, 'sched_getaffinity', return_value=range(16), create=True):
            args = beta.parse(['--beta','-avx512'])
            self.assertEqual((args.backend, args.threads), ('avx512',15))
            self.assertEqual(beta.parse(['--beta','-avx512','-cuda']).backend, 'hybrid')
            self.assertEqual(beta.parse(['--beta','-cuda']).threads, 512)
            with self.assertRaises(ValueError):
                beta.parse(['--beta','-auto','-cuda'])

    def test_same_offer_reuses_protected_generation(self):
        reader = Reader()
        with tempfile.TemporaryDirectory() as tmp:
            store = Path(tmp)
            first = beta.stage(reader, store, reader.offer)
            self.assertEqual(beta.stage(reader, store, reader.offer), first)
            self.assertEqual(reader.downloads,[('beta','a'*40,'test','b'*64,12)])
            self.assertEqual(len(list(store.iterdir())),1)

    def test_offer_change_preserves_previous_generation(self):
        reader = Reader()
        with tempfile.TemporaryDirectory() as tmp:
            store = Path(tmp)
            previous = beta.stage(reader, store, reader.offer)
            reader.offer = dict(reader.offer, archive_sha256='d'*64)
            reader.moves_after_extract = True
            with self.assertRaisesRegex(ValueError, 'published offer changed'):
                beta.stage(reader, store, reader.offer)
            self.assertEqual(list(store.iterdir()),[previous.parent])


if __name__ == '__main__':
    unittest.main()
