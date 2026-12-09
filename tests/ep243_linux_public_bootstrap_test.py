import contextlib
from copy import deepcopy
import io
import json
from pathlib import Path
import os
import subprocess
import tempfile
import unittest
from unittest import mock


ROOT = Path(__file__).resolve().parents[1]
START = '/bin/cat <<\'PY_CODED_LINUX_NATIVE2\'\n'
END = '\nPY_CODED_LINUX_NATIVE2\n'
RUN = (ROOT / 'run.sh').read_text(encoding='utf-8')
BODY = RUN.split(START, 1)[1].split(END, 1)[0]
DISPATCH = {'__name__': 'test_dispatch'}
exec(compile(BODY, 'run.sh:PY_CODED_LINUX_NATIVE2', 'exec'), DISPATCH)
COMMIT = '1' * 40
VERSION = 'coded-miner-' + COMMIT + '-beta'
DIGEST = '2' * 64


def offer(channel):
    return {'channel': channel, 'commit': COMMIT, 'version': VERSION, 'core_profile': 243,
            'release_profile': 'anthill-v1306-unified-beta',
            'assets': {'linux': {'ok': True, 'status': 'published', 'commit': COMMIT,
                                 'version': VERSION, 'name': 'coded-miner-beta-latest.tar.gz',
                                 'sha256': DIGEST, 'size': 100000}}}


class PublicLinuxTests(unittest.TestCase):
    def setUp(self):
        self.feed = {'ok': True, 'beta': offer('beta'), 'linux_latest': offer('latest'),
                     'public_latest': {'channel': 'latest', 'commit': 'abcdef0'}}

    def test_promoted_offer_preserves_original_beta_tag_and_bytes(self):
        select = DISPATCH['select']
        self.assertEqual(select(self.feed, False), ('latest', VERSION, COMMIT, DIGEST, '100000'))
        self.assertEqual(select(self.feed, True), ('beta', VERSION, COMMIT, DIGEST, '100000'))
        self.feed['beta_disabled'] = {'disabled': True, 'commit': COMMIT}
        self.assertEqual(select(self.feed, True), ('latest', VERSION, COMMIT, DIGEST, '100000'))
        self.feed['beta'] = None
        self.assertEqual(select(self.feed, True), ('latest', VERSION, COMMIT, DIGEST, '100000'))

    def test_legacy_releases_keep_the_same_selection(self):
        self.feed.pop('linux_latest')
        self.feed['beta'] = None
        self.assertIsNone(DISPATCH['select'](self.feed, False))
        self.assertIsNone(DISPATCH['select'](self.feed, True))
        self.feed['linux_latest'] = offer('latest')
        self.feed['beta'] = {'commit': COMMIT, 'version': VERSION, 'core_profile': 239, 'stage': 'complete'}
        self.assertIsNone(DISPATCH['select'](self.feed, True))
        self.assertEqual(DISPATCH['select'](self.feed, False)[0], 'latest')
        self.feed['beta']['assets'] = {'linux': {'ok': False}}
        self.assertEqual(DISPATCH['select'](self.feed, True)[0], 'latest')

    def test_bad_native_offer_never_returns_legacy_or_falls_over_to_latest(self):
        with self.assertRaisesRegex(ValueError, 'invalid Beta channel offer'):
            DISPATCH['select'](dict(self.feed, beta=[]), True)
        for field, value in (('core_profile', '243'), ('channel', 'latest'),
                             ('version', 'negative/example'), ('release_profile', 'legacy')):
            with self.subTest(field=field):
                feed = deepcopy(self.feed)
                feed['beta'][field] = value
                with self.assertRaises(ValueError):
                    DISPATCH['select'](feed, True)
        for field, value in (('size', True), ('size', 0), ('sha256', '0' * 64), ('commit', 'e' * 40),
                             ('status', 'pending'), ('version', 'latest'), ('name', 'coded-miner-latest.tar.gz')):
            with self.subTest(asset=field):
                feed = deepcopy(self.feed)
                feed['linux_latest']['assets']['linux'][field] = value
                with self.assertRaises(ValueError):
                    DISPATCH['select'](feed, False)

    def test_authority_fails_closed_on_duplicate_json_and_non_200(self):
        with mock.patch.object(subprocess, 'check_output',
                return_value=b'{"ok":true,"linux_latest":null,"linux_latest":{}}200'):
            with self.assertRaisesRegex(ValueError, 'duplicate release channel field'):
                DISPATCH['status']()
        with mock.patch.object(subprocess, 'check_output',
                return_value=b'{"ok":true}302') as command:
            with self.assertRaises(ValueError):
                DISPATCH['status']()
            options = command.call_args.args[0]
            self.assertEqual(options[-1], DISPATCH['API'])
            self.assertNotIn('--location', options)
            self.assertEqual(command.call_args.kwargs['env']['PATH'], '/usr/bin:/bin')

    def test_dispatch_requires_same_offer_and_same_channel_before_protected_read(self):
        pin = '|'.join(('latest', VERSION, COMMIT, DIGEST, '100000'))
        changed = deepcopy(self.feed)
        changed['linux_latest']['assets']['linux']['sha256'] = '7' * 64
        with mock.patch.dict(DISPATCH, status=lambda: changed, bootstrap_fd=mock.Mock()) as api:
            with self.assertRaisesRegex(ValueError, 'offer changed'):
                api['main'](['exec', pin, '--', '--latest'])
            api['bootstrap_fd'].assert_not_called()
        with mock.patch.dict(DISPATCH, status=lambda: self.feed, bootstrap_fd=mock.Mock()) as api:
            with self.assertRaisesRegex(ValueError, 'offer changed'):
                api['main'](['exec', pin, '--', '--beta'])
            api['bootstrap_fd'].assert_not_called()

    def test_protected_receiver_is_only_exec_and_receives_original_argv(self):
        pin = '|'.join(('latest', VERSION, COMMIT, DIGEST, '100000'))
        argv = ['--latest','-avx2','--threads','4','--worker','qualified-rig']
        with mock.patch.dict(DISPATCH, status=lambda: self.feed, bootstrap_fd=lambda: 203), \
                mock.patch.object(os, 'uname', return_value=mock.Mock(machine='x86_64')), \
                mock.patch.object(os, 'set_inheritable') as hold, mock.patch.object(os, 'execve') as enter, \
                mock.patch.dict(os.environ, {'WORKER':'test-worker','CODED_RELEASE_CHANNEL_STATUS_URL':'unsafe',
                                             'PYTHONPATH':'unsafe','CODED_BETA':'yes'}, clear=True):
            DISPATCH['main'](['exec', pin, '--', *argv])
        hold.assert_called_once_with(203, True)
        self.assertEqual(enter.call_args.args[0], '/usr/bin/python3')
        self.assertEqual(enter.call_args.args[1], ['/usr/bin/python3','-I','-B','/proc/self/fd/203',
            '--public-linux-native2','latest',VERSION,COMMIT,DIGEST,'100000','--',*argv])
        self.assertEqual(enter.call_args.args[2], {'WORKER':'test-worker','CODED_BETA':'yes','PATH':'/usr/bin:/bin'})

    def test_missing_protected_receiver_is_terminal_before_legacy(self):
        pin = '|'.join(('latest', VERSION, COMMIT, DIGEST, '100000'))
        with mock.patch.dict(DISPATCH, status=lambda: self.feed,
                             bootstrap_fd=mock.Mock(side_effect=FileNotFoundError)), \
                mock.patch.object(os, 'uname', return_value=mock.Mock(machine='x86_64')), \
                mock.patch.object(os, 'execve') as execve:
            with self.assertRaises(FileNotFoundError):
                DISPATCH['main'](['exec', pin, '--', '--latest'])
        execve.assert_not_called()
        self.assertLess(RUN.index('PY_CODED_LINUX_NATIVE2'), RUN.index('exec bash "$coded_v70_base"'))
        self.assertIn('[[ "$coded_linux_status" == 42 ]] || exit "$coded_linux_status"', RUN)

    def test_beta_request_precedence_matches_public_start(self):
        choice = DISPATCH['beta_requested']
        for value in ('yes','beta','TRUE','1'):
            self.assertTrue(choice([], {'BETA':value}))
            self.assertFalse(choice(['--latest'], {'BETA':value}))
        self.assertTrue(choice([], {'CODED_BETA_REQUESTED':'', 'BETA':'yes'}))
        self.assertFalse(choice([], {'CODED_BETA_REQUESTED':'0', 'BETA':'yes'}))
        self.assertTrue(choice(['--latest','--beta'], {}))
        self.assertFalse(choice([], {}))

    def test_legacy_patched_poll_declines_before_tar_or_stop(self):
        original = subprocess.check_output(['git', 'show',
            'd8ddc3f38a105233a6327920373a3ebb2939a55f:run.sh'], cwd=ROOT, text=True)
        patcher = (ROOT / 'runtime/run-v5-patch.py').read_text(encoding='utf-8')
        module = {'__name__':'fixture_patcher'}
        exec(compile(patcher, 'runtime/run-v5-patch.py', 'exec'), module)
        output = module['transform'](original, 'https://example.invalid/console.py')
        poll = output.index('[ "$effective_line" != "native2-hold" ] || continue')
        self.assertGreater(output.index('tar -xzf "$tar_file"', poll), poll)
        self.assertGreater(output.index('touch "$STATE_DIR/restart.required"', poll), poll)
        with tempfile.TemporaryDirectory() as name:
            script = Path(name) / 'generated.sh'
            script.write_text(output, encoding='utf-8')
            subprocess.run(['bash','-n',str(script)], check=True)
        offset = output.index('<<\'PYSEL\'') + len('<<\'PYSEL\'\n')
        selection = output[offset:output.index('\nPYSEL\n',offset)]
        for desired, family, expect in [('0','linux-amd64','native2-hold'),
                                        ('1','linux-amd64','native2-hold'),
                                        ('1','macos-arm64','beta'), ('0','macos-arm64','latest')]:
            with self.subTest(channel=desired, platform=family):
                with mock.patch.dict(os.environ, STATUS_JSON=json.dumps(self.feed)), \
                        mock.patch('sys.argv', ['fixture',desired,family]), contextlib.redirect_stdout(io.StringIO()) as out, \
                        contextlib.suppress(SystemExit):
                    exec(selection, {})
                self.assertEqual(out.getvalue().split('|',1)[0].strip(),expect)


if __name__ == '__main__':
    unittest.main()
