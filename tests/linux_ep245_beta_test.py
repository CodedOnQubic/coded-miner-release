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

    def test_only_untouched_cold_install_can_follow_identical_archive(self):
        old = Reader().offer
        new = dict(old, channel='latest')
        with patch.object(beta, 'unused_install', return_value='same') as inspect:
            beta.update_stop('cold', 'state', 'same', old, new)
            inspect.assert_called_once_with('state')
            for result, opening, target in (
                ('cold', None, new), ('cold', 'changed', new), ('partial', 'same', new),
                ('cold', 'same', old), ('cold', 'same', dict(new, archive_sha256='e'*64)),
                ('cold', 'same', dict(new, source_commit='e'*40)),
                ('cold', 'same', dict(new, version='different')),
            ):
                with self.assertRaises(ValueError):
                    beta.update_stop(result, 'state', opening, old, target)
            beta.update_stop('bank', 'state', None, old, new)

    def test_unopened_inventory_rejects_extra_files(self):
        from types import SimpleNamespace
        def regular(path, empty=False):
            return path.read_bytes(), path.stat().st_ino
        def directory(path):
            return path, path.stat().st_ino
        owner = SimpleNamespace(_regular=regular, _directory=directory,
                                _bounded_names=lambda p: {f.name for f in p.iterdir()})
        with tempfile.TemporaryDirectory() as tmp, patch.dict('sys.modules', ant_v3_owner=owner):
            state = Path(tmp)
            root = state/'protocol-nonce-owner-v1'
            root.mkdir()
            for name in ('.runtime-mode.lock','public-runtime-identity-v1.json'):
                (state/name).write_bytes(b'test')
            for name in ('.allocator.lock','enrollment.json','inventory.json'):
                (root/name).write_bytes(b'test')
            report = dict(originals=[], provisionalDomains={}, localAdmissionBlockers=[], modeRoots=[str(state)])
            (root/'inventory.json').write_text(json.dumps(dict(inventoryReport=report)))
            layout = 'runtime-layout-v1.json'
            (state/layout).write_bytes(b'solo')
            digest = beta.hashlib.sha256(b'solo').hexdigest()
            key = beta.hashlib.sha256((json.dumps({layout: [None, digest]}, indent=2) + '\n').encode()).hexdigest()
            folder = state/'layout-transitions'/key
            folder.mkdir(parents=True)
            receipt = dict(schema='coded.ant-v3.layout-transition.v1', id=key,
                           files={layout: dict(before=None, after=digest)})
            (folder/'completed.json').write_text(json.dumps(receipt, sort_keys=True)+'\n')
            (folder/(layout+'.after')).write_bytes(b'solo')
            initial = beta.unused_install(state)
            self.assertIsNotNone(initial)
            for path in (root/('a'*64+'.intent.json'), root/('a'*64+'.json'),
                         folder/'runtime-layout-v1.json.before', folder.parent/'second',
                         state/'ant-v3-work-scopes-v1', state/'bank-stop-v1.json',
                         state/'ant-v3-active-submit-v1.json', state/'unknown'):
                path.touch()
                self.assertIsNone(beta.unused_install(state))
                path.unlink()
            (folder/(layout+'.after')).write_bytes(b'other')
            self.assertIsNone(beta.unused_install(state))
            (folder/(layout+'.after')).write_bytes(b'solo')
            (root/'enrollment.json').write_bytes(b'changed')
            self.assertNotEqual(initial, beta.unused_install(state))

    def test_channel_priority(self):
        with patch.object(beta.os, 'sched_getaffinity', return_value=range(16), create=True), \
                patch.dict(beta.os.environ, {}, clear=True):
            self.assertEqual(beta.parse([]).channel, 'latest')
            self.assertEqual(beta.parse(['-beta']).channel, 'beta')
            beta.os.environ['CODED_BETA'] = 'yes'
            self.assertEqual(beta.parse([]).channel, 'beta')
            self.assertEqual(beta.parse(['--latest']).channel, 'latest')

    def test_channel_promoted_without_new_archive(self):
        reader = Reader()
        before = reader.offer
        after = dict(before, channel='latest')
        real_status = dict(beta=None, linux_latest=after, beta_disabled=dict(
            disabled=True, commit=before['source_commit'], beta_version='test', public_version='test',
            reason='native2_global_beta_promoted_to_latest'))
        with tempfile.TemporaryDirectory() as tmp:
            store = Path(tmp)
            first = beta.stage(reader, store, before)
            with patch.object(reader, '_status', return_value=real_status), \
                    patch.object(reader, 'channel_offer', side_effect=lambda doc, ch: doc[
                        'linux_latest' if ch == 'latest' else ch]):
                self.assertEqual(beta.select(reader, 'beta', before), after)
                self.assertEqual(beta.select(reader, 'beta'), after)
                self.assertEqual(beta.select(reader, 'latest'), after)
                for key, wrong in [('disabled', 1), ('disabled', False), ('commit', 'c'*40),
                                   ('beta_version', 'x'), ('public_version', 'x'), ('reason', 'withdrawn')]:
                    bad = dict(real_status, beta_disabled=dict(real_status['beta_disabled'], **{key:wrong}))
                    with self.subTest(key=key), patch.object(reader, '_status', return_value=bad), \
                            self.assertRaises(ValueError):
                        beta.select(reader, 'beta', before)
                for bad in [dict(before, channel='latest'), dict(before, archive_sha256='0'*64),
                            dict(before, archive_size=13), dict(before, source_commit='0'*40)]:
                    with self.assertRaises(ValueError):
                        beta.select(reader, 'beta', bad)
                for bad in [{}, dict(real_status, beta_disabled=None), dict(real_status, beta_disabled=True)]:
                    with patch.object(reader, '_status', return_value=bad), self.assertRaises(ValueError):
                        beta.select(reader, 'beta', before)
            reader.offer = after
            second = beta.stage(reader, store, after)
            self.assertNotEqual(first, second)
            self.assertEqual(beta.stage(reader, store, after), second)
            self.assertEqual([x[0] for x in reader.downloads], ['beta', 'latest'])
            self.assertTrue(first.exists())

    def test_unqualified_latest_never_selects_beta(self):
        reader = Reader()
        reader._status = lambda: dict(beta=reader.offer)
        with patch.object(reader, 'channel_offer', side_effect=ValueError('not public')) as select:
            with self.assertRaises(ValueError):
                beta.select(reader, 'latest')
            select.assert_called_once_with(reader._status(), 'latest')


if __name__ == '__main__':
    unittest.main()
