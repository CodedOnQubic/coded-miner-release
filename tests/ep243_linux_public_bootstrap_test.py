import contextlib
from copy import deepcopy
import errno
import hashlib
import io
import json
from pathlib import Path
import os
import subprocess
import sys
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

    def test_exact_successor_and_measured_predecessor_are_separate(self):
        members = DISPATCH['embedded_receiver']()
        self.assertEqual(len(members), 11)
        self.assertEqual(hashlib.sha256(members[DISPATCH['BOOTSTRAP']]).hexdigest(),
                         '407f531d99adab52dbdad36fff0fe978692fed7a0d083afa1173c8c8d3b3676f')
        self.assertEqual(DISPATCH['LEGACY_RECEIVER_SHA256'],
                         'ea9bf30bb8d593b2350202a2fa61c273be997781d93a2a752d422e7f0235bb20')
        with mock.patch.dict(DISPATCH, original_bytes=lambda *_: b'unreviewed predecessor',
                             install_receiver=mock.Mock()) as api:
            with self.assertRaisesRegex(ValueError, 'unsupported Linux receiver predecessor'):
                api['select_receiver'](200, 201)
            api['install_receiver'].assert_not_called()
        with self.assertRaisesRegex(ValueError, 'Linux receiver target denied'):
            DISPATCH['activate_receiver'](200, 'stage', '../unreviewed')

    def test_promoted_offer_preserves_original_beta_tag_and_bytes(self):
        select = DISPATCH['select']
        self.assertEqual(select(self.feed, False), ('latest', VERSION, COMMIT, DIGEST, '100000'))
        self.assertEqual(select(self.feed, True), ('beta', VERSION, COMMIT, DIGEST, '100000'))
        self.feed['beta_disabled'] = {'disabled': True, 'commit': COMMIT}
        self.assertEqual(select(self.feed, True), ('latest', VERSION, COMMIT, DIGEST, '100000'))
        self.feed['beta'] = None
        self.assertEqual(select(self.feed, True), ('latest', VERSION, COMMIT, DIGEST, '100000'))

    def test_qc_uses_only_the_scoped_latest_and_never_uses_beta_or_legacy(self):
        selected = DISPATCH['selected_offer']
        self.assertEqual(selected(self.feed, ('-qc', '--beta', '-cuda'), {'BETA': 'yes'}),
                         ('latest', VERSION, COMMIT, DIGEST, '100000'))
        self.feed['linux_latest'] = None
        with self.assertRaisesRegex(ValueError, 'wrong EP243 Linux channel or release profile'):
            selected(self.feed, ('-qc', '-cuda'), {})
        self.assertEqual(selected(self.feed, ('--beta', '-cuda'), {})[0], 'beta')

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

    def test_missing_or_unusable_system_curl_stops_before_provisioning(self):
        for error in (FileNotFoundError(errno.ENOENT, 'fixture'), PermissionError(errno.EACCES, 'fixture')):
            with self.subTest(error=type(error).__name__), \
                    mock.patch.object(subprocess, 'check_output', side_effect=error) as command, \
                    mock.patch.dict(DISPATCH, bootstrap_fd=mock.Mock()) as api:
                pin = '|'.join(('beta', VERSION, COMMIT, DIGEST, '100000'))
                with self.assertRaisesRegex(ValueError, 'Install your Linux distribution'):
                    api['main'](['exec', pin, '--', '--beta'])
                self.assertEqual(command.call_args.args[0][0], '/usr/bin/curl')
                self.assertEqual(command.call_count, 1)
                api['bootstrap_fd'].assert_not_called()

    def test_authority_accepts_the_deployed_channel_status_without_top_level_ok(self):
        response = dict(self.feed, marker='M1091V50O_FINAL_CHANNEL_STATUS_AFTER_PROMOTION')
        response.pop('ok')
        with mock.patch.object(subprocess, 'check_output', return_value=json.dumps(response).encode() + b'200'):
            status = DISPATCH['status']()
            self.assertEqual(DISPATCH['select'](status, True), ('beta', VERSION, COMMIT, DIGEST, '100000'))
            self.assertEqual(DISPATCH['select'](status, False), ('latest', VERSION, COMMIT, DIGEST, '100000'))
        for invalid in (
                dict(response, ok=False),
                dict(response, marker='unknown', ok=True),
                {key: value for key, value in response.items() if key != 'linux_latest'}):
            with self.subTest(invalid=invalid):
                with mock.patch.object(subprocess, 'check_output', return_value=json.dumps(invalid).encode() + b'200'):
                    with self.assertRaisesRegex(ValueError, 'invalid release channel response'):
                        DISPATCH['status']()

    def test_authority_accepts_the_legacy_success_envelope(self):
        response = dict(self.feed, marker='M1091V49B_BETA_DEV_FLOW_API', beta=None)
        response.pop('linux_latest')
        with mock.patch.object(subprocess, 'check_output', return_value=json.dumps(response).encode() + b'200'):
            self.assertIsNone(DISPATCH['select'](DISPATCH['status'](), False))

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

    def test_headless_direct_and_qc_use_only_their_private_state_roles(self):
        pin = '|'.join(('beta', VERSION, COMMIT, DIGEST, '100000'))
        with tempfile.TemporaryDirectory() as name:
            state = Path(name).resolve()
            base = state / 'runtime'
            ticket = state / 'partner-admission'
            ticket.write_bytes(b'local.fixture\n')
            ticket.chmod(0o600)
            for qc in (False, True):
                with self.subTest(qc=qc):
                    environment = {'CODED_BASE_DIR':str(base), 'WORKER':'headless-fixture', 'CODED_BETA_REQUESTED':'1',
                                   'POOL':'127.0.0.1:7591' if qc else 'pool.example.invalid:7777'}
                    environment['CODED_POOL'] = environment['POOL']
                    if qc:
                        environment['CODED_PARTNER_ADMISSION_FILE'] = str(ticket)
                    with mock.patch.dict(DISPATCH, status=lambda:self.feed, bootstrap_fd=lambda:203), \
                            mock.patch.object(os, 'uname', return_value=mock.Mock(machine='x86_64')), \
                            mock.patch.object(os, 'set_inheritable'), mock.patch.object(os, 'execve') as enter, \
                            mock.patch.object(os, 'read', side_effect=AssertionError('no ticket-byte reads')), \
                            mock.patch.dict(os.environ, dict(environment, UNREVIEWED_SECRET='ignored'), clear=True):
                        DISPATCH['main'](['exec', pin, '--', '--beta', '-avx2'])
                    self.assertEqual(enter.call_args.args[2], dict(environment, PATH='/usr/bin:/bin'))
                    self.assertNotIn(str(ticket), enter.call_args.args[1])
                    self.assertFalse(base.exists(), 'dispatcher does not write the runtime root')
            base.mkdir(mode=0o700)
            self.assertEqual(DISPATCH['headless_bindings']({'CODED_BASE_DIR':str(base)}), {'CODED_BASE_DIR':str(base)})

    def test_unsafe_headless_roles_never_reach_the_receiver(self):
        pin = '|'.join(('beta', VERSION, COMMIT, DIGEST, '100000'))
        with tempfile.TemporaryDirectory() as name:
            state = Path(name).resolve()
            base = state / 'runtime'
            case = {'CODED_BASE_DIR':str(base),'POOL':'127.0.0.1:7591','CODED_POOL':'127.0.0.1:7591',
                    'CODED_PARTNER_ADMISSION_FILE': str(state / 'other-state' / 'partner-admission')}
            with mock.patch.dict(DISPATCH, status=lambda:self.feed, bootstrap_fd=mock.Mock()) as api, \
                    mock.patch.object(os, 'uname', return_value=mock.Mock(machine='x86_64')), \
                    mock.patch.dict(os.environ, case, clear=True):
                with self.assertRaisesRegex(ValueError, 'share the runtime state'):
                    api['main'](['exec', pin, '--', '--beta'])
                api['bootstrap_fd'].assert_not_called()
            case['CODED_PARTNER_ADMISSION_FILE'] = str(state/'partner-admission')
            with self.assertRaisesRegex(ValueError, 'matching loopback transport'):
                DISPATCH['headless_bindings'](dict(case, POOL='pool.example.invalid:7777'))
            with self.assertRaisesRegex(ValueError, 'private Headless runtime role'):
                DISPATCH['headless_bindings'](dict(case, CODED_BASE_DIR=str(state)+'/./runtime'))
            with self.assertRaisesRegex(ValueError, 'private Headless runtime role'):
                DISPATCH['headless_bindings']({'CODED_PARTNER_ADMISSION_FILE':case['CODED_PARTNER_ADMISSION_FILE']})
            state.chmod(0o755)
            with self.assertRaisesRegex(ValueError, 'state directory must be private'):
                DISPATCH['headless_bindings'](case)
            state.chmod(0o700)
            base.mkdir(mode=0o755)
            with self.assertRaisesRegex(ValueError, 'runtime directory must be private'):
                DISPATCH['headless_bindings'](case)
            base.rmdir()
            base.symlink_to(state)
            with self.assertRaisesRegex(ValueError, 'role unavailable'):
                DISPATCH['headless_bindings'](case)
            base.unlink()
            ticket = state / 'partner-admission'
            ticket.write_bytes(b'local.fixture\n')
            ticket.chmod(0o644)
            with self.assertRaisesRegex(ValueError, 'private regular Headless admission'):
                DISPATCH['headless_bindings'](case)
            ticket.chmod(0o600)
            ticket.write_bytes(b'..')
            with self.assertRaisesRegex(ValueError, 'private regular Headless admission'):
                DISPATCH['headless_bindings'](case)
            ticket.write_bytes(b'local.fixture\n')
            os.link(ticket, state / 'extra-link')
            with self.assertRaisesRegex(ValueError, 'private regular Headless admission'):
                DISPATCH['headless_bindings'](case)
            ticket.unlink()
            ticket.symlink_to(state / 'extra-link')
            with self.assertRaisesRegex(ValueError, 'role unavailable') as failure:
                DISPATCH['headless_bindings'](case)
            self.assertNotIn(str(state), str(failure.exception))

    def test_direct_single_gpu_cohort_reaches_only_the_protected_receiver(self):
        pin = '|'.join(('beta', VERSION, COMMIT, DIGEST, '100000'))
        uuid = 'GPU-12345678-9abc-4def-8123-456789abcdef'
        gpu = {'CODED_HEADLESS_GPU_UUID':uuid, 'CUDA_VISIBLE_DEVICES':uuid,
               'CUDA_DEVICE_ORDER':'PCI_BUS_ID', 'CODED_HEADLESS_EXPECTED_NAMESPACE':'2147483648'}
        with tempfile.TemporaryDirectory() as name:
            base = Path(name).resolve()/'runtime'
            env = {'CODED_BASE_DIR':str(base), 'WORKER':'test-direct', 'WALLET':'A' * 60, **gpu}
            with mock.patch.dict(DISPATCH, status=lambda:self.feed, bootstrap_fd=lambda:203), \
                    mock.patch.object(os, 'uname', return_value=mock.Mock(machine='x86_64')), \
                    mock.patch.object(os, 'set_inheritable') as hold, mock.patch.object(os, 'execve') as enter, \
                    mock.patch.dict(os.environ, dict(env, UNREVIEWED_GPU_FD='231'), clear=True):
                DISPATCH['main'](['exec', pin, '--', '--beta', '-cuda'])
            hold.assert_called_once_with(203, True)
            self.assertEqual(enter.call_args.args[2], dict(env, PATH='/usr/bin:/bin'))
            self.assertEqual(enter.call_args.args[1][-3:], ['--','--beta','-cuda'])
            self.assertFalse(base.exists(), 'dispatcher does not write the runtime root')

    def test_partial_or_unsupported_gpu_cohort_stays_held(self):
        uuid = 'GPU-12345678-9abc-4def-8123-456789abcdef'
        gpu = {'CODED_HEADLESS_GPU_UUID':uuid, 'CUDA_VISIBLE_DEVICES':uuid,
               'CUDA_DEVICE_ORDER':'PCI_BUS_ID', 'CODED_HEADLESS_EXPECTED_NAMESPACE':'2147483648'}
        with tempfile.TemporaryDirectory() as name:
            base = str(Path(name).resolve()/'runtime')
            env = {'CODED_BASE_DIR':base, **gpu}
            for field in gpu:
                with self.subTest(missing=field), self.assertRaisesRegex(ValueError, 'complete Direct Headless GPU'):
                    DISPATCH['headless_bindings']({key:value for key,value in env.items() if key != field}, ['-cuda'])
            for change,args,reason in (
                ({'CUDA_VISIBLE_DEVICES':'0'}, ['-cuda'], 'GPU visibility'),
                ({'CODED_HEADLESS_GPU_UUID':uuid.upper()}, ['-cuda'], 'GPU visibility'),
                ({'CUDA_DEVICE_ORDER':'FASTEST_FIRST'}, ['-cuda'], 'GPU visibility'),
                ({'CODED_HEADLESS_EXPECTED_NAMESPACE':'2147483647'}, ['-cuda'], 'GPU namespace'),
                ({'CODED_HEADLESS_EXPECTED_NAMESPACE':'4294967296'}, ['-cuda'], 'GPU namespace'),
                ({'CODED_HEADLESS_RESOURCE_PROFILE':'grouped'}, ['-cuda'], 'grouped Headless'),
                ({'CODED_PARTNER_ADMISSION_FILE':str(Path(base).parent/'partner-admission')}, ['-cuda'], 'complete Direct Headless GPU'),
                ({}, [], 'explicit Direct Headless CUDA'),
                ({}, ['-avx2','-cuda'], 'explicit Direct Headless CUDA'),
            ):
                with self.subTest(change=change,args=args), self.assertRaisesRegex(ValueError, reason):
                    DISPATCH['headless_bindings'](dict(env, **change), args)
            with self.assertRaisesRegex(ValueError, 'complete Direct Headless GPU'):
                DISPATCH['headless_bindings']({'CODED_BASE_DIR':base}, ['-cuda'])
            with self.assertRaisesRegex(ValueError, 'complete Direct Headless GPU'):
                DISPATCH['headless_bindings'](gpu, ['-cuda'])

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



@unittest.skipUnless(sys.platform == 'linux' and os.geteuid() == 0, 'isolated Linux root filesystem required')
class FirstReceiverInstallTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.opt = self.root / 'opt'
        self.opt.mkdir(mode=0o755)
        self.installed = self.opt / 'coded-miner'
        actual_open = os.open

        def isolated_open(path, flags, *args, **kwargs):
            return actual_open(self.root if path == '/' else path, flags, *args, **kwargs)

        opening = mock.patch.object(os, 'open', side_effect=isolated_open)
        opening.start()
        self.addCleanup(opening.stop)

    def start(self):
        return DISPATCH['bootstrap_fd']()

    def test_exact_cold_install_and_idempotent_restart(self):
        fd = self.start()
        self.addCleanup(os.close, fd)
        original = self.installed.stat()
        expected = DISPATCH['embedded_receiver']()
        self.assertEqual(len(expected), 11)
        for name, raw in expected.items():
            self.assertEqual((self.installed / name).read_bytes(), raw)
        self.assertEqual(os.fstat(fd).st_ino, (self.installed / DISPATCH['BOOTSTRAP']).stat().st_ino)
        store = self.installed / DISPATCH['RECEIVER_STORE']
        self.assertEqual(list(store.iterdir()), [])
        candidate = store / 'beta-previous'
        candidate.mkdir()
        with mock.patch.dict(DISPATCH, embedded_receiver=mock.Mock(side_effect=AssertionError('unexpected rewrite'))):
            os.close(self.start())
        self.assertTrue(candidate.is_dir())
        self.assertEqual(self.installed.stat().st_ino, original.st_ino)
        self.assertEqual(list(self.opt.iterdir()), [self.installed])

    def test_unprotected_parent_and_unprivileged_first_install(self):
        self.opt.chmod(0o777)
        with self.assertRaisesRegex(ValueError, 'unprotected Linux bootstrap directory'):
            self.start()
        self.opt.chmod(0o755)
        with mock.patch.object(os, 'geteuid', return_value=1000):
            with self.assertRaisesRegex(ValueError, 'requires root'):
                self.start()
        self.assertEqual(list(self.opt.iterdir()), [])

    def test_partial_and_symlink_targets_are_preserved(self):
        self.installed.mkdir()
        marker = self.installed / 'foreign'
        marker.write_bytes(b'old')
        with self.assertRaises(FileNotFoundError):
            self.start()
        self.assertEqual(marker.read_bytes(), b'old')
        self.installed.rename(self.opt / 'foreign-dir')
        self.installed.symlink_to(self.opt / 'foreign-dir')
        with self.assertRaises(OSError):
            self.start()
        self.assertTrue(self.installed.is_symlink())

    def test_modified_helper_and_extra_root_member_are_refused(self):
        os.close(self.start())
        extra = self.installed / 'unknown'
        extra.touch()
        with self.assertRaisesRegex(ValueError, 'foreign Linux receiver entries'):
            self.start()
        extra.unlink()
        helper = self.installed / 'core243_public_package.py'
        helper.chmod(0o644)
        helper.write_bytes(b'changed original')
        with self.assertRaisesRegex(ValueError, 'Linux receiver tool SHA mismatch'):
            self.start()
        self.assertEqual(helper.read_bytes(), b'changed original')

    def test_failed_activation_rolls_back_only_fresh_scratch(self):
        unrelated = self.opt / 'do-not-touch'
        unrelated.touch()
        with mock.patch.dict(DISPATCH, activate_receiver=mock.Mock(side_effect=OSError(errno.ENOSPC, 'fixture'))):
            with self.assertRaises(OSError) as error:
                self.start()
        self.assertEqual(error.exception.errno, errno.ENOSPC)
        self.assertEqual(list(self.opt.iterdir()), [unrelated])

    def test_atomic_passthrough_refuses_even_empty_competing_directory(self):
        original_activate = DISPATCH['activate_receiver']
        created = []

        def race(parent, stage, target='coded-miner'):
            self.installed.mkdir()
            created.append(self.installed.stat().st_ino)
            original_activate(parent, stage, target)

        with mock.patch.dict(DISPATCH, activate_receiver=race):
            with self.assertRaises(FileNotFoundError):
                self.start()
        self.assertEqual(self.installed.stat().st_ino, created[0])
        self.assertEqual(list(self.installed.iterdir()), [])
        self.assertEqual(list(self.opt.iterdir()), [self.installed])

    def test_corrupted_bundle_never_creates_target_or_scratch(self):
        with mock.patch.dict(DISPATCH, RECEIVER_BUNDLE_SHA256='0' * 64):
            with self.assertRaisesRegex(ValueError, 'Linux receiver bundle SHA mismatch'):
                self.start()
        self.assertEqual(list(self.opt.iterdir()), [])


@unittest.skipUnless(sys.platform == 'linux' and os.geteuid() == 0, 'isolated Linux root filesystem required')
class ExistingReceiverGenerationTests(unittest.TestCase):
    # Reuse setup/entry only, without repeating the first-install test cases.
    setUp = FirstReceiverInstallTests.setUp
    start = FirstReceiverInstallTests.start
    def legacy(self):
        original = subprocess.check_output(['git', 'show',
            '56f5ff2cb60ae6145d418539b9ae29c4937681c0:run.sh'], cwd=ROOT)
        self.assertEqual(hashlib.sha256(original).hexdigest(),
                         '4030cc013026698bccc06502bf231153bb9ae277c288e104d9c1eae18d339c6d')
        body = original.decode().split(START, 1)[1].split(END, 1)[0]
        legacy = {'__name__': 'genuine_a3_predecessor'}
        exec(compile(body, 'exact-predecessor-dispatcher', 'exec'), legacy)
        self.installed.mkdir(mode=0o700)
        members = legacy['embedded_receiver']()
        for name, raw in members.items():
            target = self.installed / name
            target.write_bytes(raw)
            target.chmod(0o444)
        store = self.installed / DISPATCH['RECEIVER_STORE']
        store.mkdir(mode=0o700)
        sentinel = store / 'preserved-existing-package'
        sentinel.write_bytes(b'original package fixture')
        self.private_state = self.root / 'private-state'
        self.private_state.mkdir(mode=0o700)
        (self.private_state / 'checkpoint').write_bytes(b'original cursor fixture')
        self.predecessor = legacy
        self.original_members = members
        self.original_root = self.installed.stat()
        self.original_store = store.stat()
        return store

    def assert_old_unchanged(self):
        # A read-only directory listing may legitimately update atime.
        stable = lambda info: (info.st_dev, info.st_ino, info.st_mode, info.st_uid, info.st_gid,
                               info.st_nlink, info.st_size, info.st_mtime_ns, info.st_ctime_ns)
        self.assertEqual(stable(self.installed.stat()), stable(self.original_root))
        store = self.installed / DISPATCH['RECEIVER_STORE']
        self.assertEqual(stable(store.stat()), stable(self.original_store))
        self.assertEqual((store / 'preserved-existing-package').read_bytes(), b'original package fixture')
        self.assertEqual((self.private_state / 'checkpoint').read_bytes(), b'original cursor fixture')
        for name, raw in self.original_members.items():
            self.assertEqual((self.installed / name).read_bytes(), raw)

    def generation(self):
        return self.opt / ('coded-miner-receiver-' + DISPATCH['RECEIVER_SHA256'])

    def test_existing_a3_selects_exact_sibling_without_overlay_or_store_move(self):
        self.legacy()
        fd = self.start()
        try:
            self.assertEqual(os.fstat(fd).st_ino, (self.generation() / DISPATCH['BOOTSTRAP']).stat().st_ino)
            # The productive interpreter reopens this exact kernel FD path;
            # verification has already consumed the original OFD's offset.
            with open('/proc/self/fd/' + str(fd), 'rb') as executed:
                self.assertEqual((os.fstat(executed.fileno()).st_dev, os.fstat(executed.fileno()).st_ino),
                                 (os.fstat(fd).st_dev, os.fstat(fd).st_ino))
                self.assertEqual(hashlib.sha256(executed.read()).hexdigest(), DISPATCH['RECEIVER_SHA256'])
            self.assertEqual({p.name for p in self.generation().iterdir()}, set(DISPATCH['embedded_receiver']()))
            self.assertEqual(self.generation().stat().st_mode & 0o777, 0o555)
            self.assertFalse((self.generation() / DISPATCH['RECEIVER_STORE']).exists())
            self.assert_old_unchanged()
        finally:
            os.close(fd)

    def test_existing_generation_is_idempotent_and_old_starter_still_verifies(self):
        self.legacy()
        os.close(self.start())
        generation = self.generation().stat()
        with mock.patch.dict(DISPATCH, embedded_receiver=mock.Mock(side_effect=AssertionError('unexpected rewrite'))):
            os.close(self.start())
        self.assertEqual(self.generation().stat().st_ino, generation.st_ino)
        self.assertEqual(self.generation().stat().st_mtime_ns, generation.st_mtime_ns)
        self.assertEqual(self.generation().stat().st_ctime_ns, generation.st_ctime_ns)
        # Restore is explicit invocation of the unchanged, pinned old starter.
        # No automatic fallback and no package/state migration is introduced.
        os.close(self.predecessor['bootstrap_fd']())
        self.assert_old_unchanged()

    def test_modified_predecessor_refuses_before_creating_generation(self):
        self.legacy()
        member = self.installed / 'core243_public_package.py'
        member.chmod(0o644)
        member.write_bytes(b'unknown modified predecessor')
        with self.assertRaisesRegex(ValueError, 'Linux receiver tool SHA mismatch'):
            self.start()
        self.assertFalse(self.generation().exists())

    def test_modified_generation_is_held_without_legacy_fallback(self):
        self.legacy()
        os.close(self.start())
        member = self.generation() / DISPATCH['BOOTSTRAP']
        member.chmod(0o644)
        member.write_bytes(b'unknown modified successor')
        with self.assertRaisesRegex(ValueError, 'Linux bootstrap protected SHA mismatch'):
            self.start()
        self.assert_old_unchanged()

    def test_failed_sibling_activation_preserves_all_original_roles(self):
        self.legacy()
        with mock.patch.dict(DISPATCH, activate_receiver=mock.Mock(side_effect=OSError(errno.ENOSPC, 'fixture'))):
            with self.assertRaises(OSError):
                self.start()
        self.assertEqual(list(self.opt.iterdir()), [self.installed])
        self.assert_old_unchanged()

    def test_symlink_generation_is_never_followed_or_replaced(self):
        self.legacy()
        foreign = self.root / 'unreviewed'
        foreign.mkdir()
        self.generation().symlink_to(foreign)
        with self.assertRaises(OSError):
            self.start()
        self.assertTrue(self.generation().is_symlink())
        self.assertEqual(list(foreign.iterdir()), [])
        self.assert_old_unchanged()


if __name__ == '__main__':
    unittest.main()
