"""Contract checks for the protected Linux Beta launcher."""
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

SOURCE = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('linux_beta', SOURCE/'runtime/linux-ep245-beta.py')
beta = importlib.util.module_from_spec(spec)
spec.loader.exec_module(beta)


class Reader:
    ORIGIN = '.coded-core245-published-origin.json'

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
    def test_exact_backend_arguments(self):
        with patch.object(beta.os, 'sched_getaffinity', return_value=range(16), create=True):
            args = beta.parse(['--beta','-avx512'])
            self.assertEqual((args.backend, args.threads), ('avx512',15))
            self.assertEqual(beta.parse(['--beta','-avx512','-cuda']).backend, 'hybrid')
            self.assertEqual(beta.parse(['--beta','-cuda']).threads, 128)
            with self.assertRaises(ValueError):
                beta.parse(['--beta','-auto','-cuda'])

    def test_archive_before_import(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            for packet in (b'', b'x' * beta.READER_SIZE):
                with self.assertRaisesRegex(ValueError, 'digest mismatch'):
                    beta.unpack_readers(packet, directory)
                self.assertEqual(list(directory.iterdir()), [])

    def test_ep245_affinity(self):
        with patch.object(beta.os, 'sched_getaffinity', return_value={2, 4, 6}, create=True):
            for backend in ('avx512', 'avx2', 'hybrid'):
                row = dict(BACKEND=backend, THREADS='130' if backend == 'hybrid' else '2',
                           CODED_EP245_PROFILE_BOUND='1', CODED_EP245_CPU_MASK='2,4')
                if backend == 'hybrid':
                    row['CODED_HYBRID_CPU_WORKERS'] = '2'
                self.assertEqual(beta.native_command(row, ['miner']),
                                 ['/usr/bin/taskset', '--cpu-list', '2,4', 'miner'])
                for mask in ('0,1', '2,6', '2,4,6', ''):
                    with self.assertRaisesRegex(ValueError, 'affinity'):
                        beta.native_command(dict(row, CODED_EP245_CPU_MASK=mask), ['miner'])

    def test_ep245_cuda(self):
        row = dict(BACKEND='cuda', THREADS='128', CODED_EP245_PROFILE_BOUND='1')
        self.assertEqual(beta.native_command(row, ['miner']), ['miner'])
        for bad in (dict(THREADS='512'), dict(CODED_EP245_CPU_MASK='0'),
                    dict(CODED_EP245_PROFILE_BOUND='0')):
            with self.assertRaises(ValueError):
                beta.native_command({**row, **bad}, ['miner'])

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
