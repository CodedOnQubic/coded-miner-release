import hashlib
import io
import json
import os
from pathlib import Path
import platform
import subprocess
import sys
import tarfile
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


ROOT = Path(__file__).resolve().parents[1]
COMMIT = '1' * 40
VERSION = f'coded-miner-{COMMIT}-beta'
ALIAS = 'coded-miner-macos-arm64-beta-latest.tar.gz'


@unittest.skipUnless(platform.system() == 'Darwin' and platform.machine() == 'arm64',
                     'public Mac bootstrap requires Apple Silicon')
class MacBootstrapTests(unittest.TestCase):
    def setUp(self):
        state = tempfile.TemporaryDirectory()
        self.addCleanup(state.cleanup)
        self.home = Path(state.name)
        self.output = self.home / 'launch.txt'
        self.downloads = []
        archive = io.BytesIO()
        with tarfile.open(fileobj=archive, mode='w:gz') as package:
            fixture = {
                'python/bin/python3': f'#!/bin/bash\nexec "{sys.executable}" "$@"\n',
                'coded-package-check.py': f'import sys\nassert sys.argv[2:] == {repr([COMMIT, VERSION])}\n',
                'coded-miner-macos': '''#!/bin/bash
printf '%s\n' "$CODED_MACOS_ONELINER_CHANNEL" "$CODED_POOL_API_BASE" "$CODED_RIG_ID" > "$LAUNCH_RESULT"
''',
            }
            for name, value in fixture.items():
                raw = value.encode()
                entry = tarfile.TarInfo('coded-miner/' + name)
                entry.size = len(raw)
                entry.mode = 0o755
                package.addfile(entry, io.BytesIO(raw))
        self.archive = archive.getvalue()
        self.digest = hashlib.sha256(self.archive).hexdigest()
        self.asset = {'ok': True, 'status': 'published', 'name': ALIAS, 'commit': COMMIT,
                      'version': VERSION, 'sha256': self.digest, 'size': len(self.archive)}
        self.feed = {
            'public_latest': {'commit': 'abcdef0', 'version': 'legacy'},
            'macos_latest': {'channel': 'latest', 'core_profile': 243, 'commit': COMMIT,
                             'version': VERSION, 'assets': {'macos': dict(self.asset)}},
            'beta': {'channel': 'beta', 'core_profile': 243, 'commit': COMMIT, 'version': VERSION,
                     'status': 'completed', 'stage': 'complete', 'assets': {'macos': dict(self.asset)}},
        }
        case = self

        class FixtureHandler(BaseHTTPRequestHandler):
            def do_GET(self):
                case.downloads.append(self.path)
                if self.path == '/status':
                    data = json.dumps(case.feed).encode()
                elif self.path == '/tags/' + VERSION:
                    data = json.dumps({'assets': [{
                        'name': ALIAS, 'digest': 'sha256:' + case.digest,
                        'browser_download_url': case.origin + '/download/' + VERSION + '/' + ALIAS,
                    }]}).encode()
                elif self.path == '/download/' + VERSION + '/' + ALIAS:
                    data = case.archive
                else:
                    self.send_error(404)
                    return
                self.send_response(200)
                self.send_header('Content-Length', str(len(data)))
                self.end_headers()
                self.wfile.write(data)

            def log_message(self, *_):
                pass

        server = ThreadingHTTPServer(('127.0.0.1', 0), FixtureHandler)
        self.origin = 'http://127.0.0.1:' + str(server.server_port)
        self.addCleanup(server.server_close)
        worker = threading.Thread(target=server.serve_forever)
        worker.start()
        self.addCleanup(worker.join)
        self.addCleanup(server.shutdown)

    def run_bootstrap(self, *args, stage_only=False):
        env = {
            'HOME': str(self.home), 'PATH': '/usr/bin:/bin', 'WALLET': 'A' * 60, 'WORKER': 'MacFixture',
            'CODED_ALLOW_FEATURE_VALIDATION': '1', 'CODED_MAC_BOOTSTRAP_LOCAL': str(ROOT / 'run-macos.sh'),
            'CODED_MAC_CHANNEL_URL': self.origin + '/status', 'CODED_MAC_RELEASE_API': self.origin + '/tags',
            'CODED_MAC_DOWNLOAD_BASE': self.origin + '/download', 'LAUNCH_RESULT': str(self.output),
            'CODED_POOL_API_BASE': 'https://previous-invalid.example',
        }
        if stage_only:
            env['CODED_MAC_STAGE_ONLY'] = '1'
        return subprocess.run(['/bin/bash', str(ROOT / 'run.sh'), '--backend=mac', *args], env=env,
                              text=True, capture_output=True, timeout=30)

    def test_ep244_stage_reports_archive_and_reuses_it_after_promotion(self):
        for key in ('beta', 'macos_latest'):
            self.feed[key]['core_profile'] = 244
        for channel in ('beta', 'latest'):
            result = self.run_bootstrap('--beta', stage_only=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn(f'MACOS_STAGE_OFFER channel={channel} archive_sha256={self.digest}', result.stdout)
            self.feed['beta_disabled'] = {'disabled': True, 'commit': COMMIT}
        self.assertEqual(sum(p.startswith('/download/') for p in self.downloads), 1)
        self.assertFalse(self.output.exists())

    def test_ep244_cannot_fall_back_to_version_only_on_bad_digest(self):
        self.feed['beta']['core_profile'] = 244
        self.feed['beta']['assets']['macos']['sha256'] = 'f' * 64
        result = self.run_bootstrap('--beta', stage_only=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(any(p.startswith('/download/') for p in self.downloads))
        self.assertFalse(self.output.exists())

    def test_ep245_stage_reports_archive_and_reuses_it_after_promotion(self):
        for key in ('beta', 'macos_latest'):
            self.feed[key]['core_profile'] = 245
        for channel in ('beta', 'latest'):
            result = self.run_bootstrap('--beta', stage_only=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn(f'MACOS_STAGE_OFFER channel={channel} archive_sha256={self.digest}', result.stdout)
            self.feed['beta_disabled'] = {'disabled': True, 'commit': COMMIT}
        self.assertEqual(sum(p.startswith('/download/') for p in self.downloads), 1)
        self.assertFalse(self.output.exists())

    def test_ep245_cannot_fall_back_to_version_only_on_bad_digest(self):
        self.feed['beta']['core_profile'] = 245
        self.feed['beta']['assets']['macos']['sha256'] = 'f' * 64
        result = self.run_bootstrap('--beta', stage_only=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(any(p.startswith('/download/') for p in self.downloads))
        self.assertFalse(self.output.exists())

    def test_ep245_requires_integer_and_consistent_identity(self):
        for key, value in (('core_profile', '245'), ('channel', 'latest')):
            with self.subTest(key=key):
                self.feed['beta'].update(core_profile=245, channel='beta')
                self.feed['beta'][key] = value
                result = self.run_bootstrap('--beta', stage_only=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(any(p.startswith('/download/') for p in self.downloads))
                self.assertFalse(self.output.exists())

    def test_promoted_beta_reuses_same_archive_and_passes_effective_channel(self):
        stage = self.run_bootstrap('--beta', stage_only=True)
        self.assertEqual(stage.returncode, 0, stage.stderr)
        self.assertFalse(self.output.exists())
        self.feed['beta_disabled'] = {'disabled': True, 'commit': COMMIT}
        result = self.run_bootstrap('--beta')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.output.read_text().splitlines(),
                         ['latest', 'https://api.codedonqubic.com', 'MacFixture'])
        self.assertEqual(sum(path.startswith('/download/') for path in self.downloads), 1)

    def test_scoped_latest_digest_mismatch_stops_before_archive_or_launch(self):
        self.feed['macos_latest']['assets']['macos']['sha256'] = '2' * 64
        result = self.run_bootstrap('--latest')
        self.assertEqual(result.returncode, 69, result.stderr)
        self.assertIn('archive SHA256 differ', result.stderr)
        self.assertFalse(self.output.exists())
        self.assertFalse(any(path.startswith('/download/') for path in self.downloads))

    def test_unavailable_platform_does_not_run_legacy_package(self):
        self.feed['macos_latest'] = None
        result = self.run_bootstrap('--latest')
        self.assertEqual(result.returncode, 69, result.stderr)
        self.assertFalse(self.output.exists())
        self.assertEqual(self.downloads, ['/status'])


if __name__ == '__main__':
    unittest.main()
