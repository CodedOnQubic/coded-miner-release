"""Only disposable directories and mocked channel data. No service or miner starts."""
import hashlib
import json
from pathlib import Path
from unittest.mock import patch, Mock
import sys
import tempfile
import unittest

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'runtime/desktop'))
import owner
import stage

SHA = 'a' * 64
ARGS = ['--beta', '--expect-archive-sha256', SHA]


class Desktop(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        stub=patch.object(owner.os, 'sched_getaffinity', create=True, return_value=set(range(32)))
        stub.start()
        self.addCleanup(stub.stop)

    def test_isolated_probe(self):
        reader = Mock()
        reader.canonical.side_effect = lambda value: json.dumps(value, sort_keys=True).encode()
        reader.read.side_effect = lambda path, cap: path.read_bytes()
        args = owner.parse(ARGS+['--probe-no-submit'])
        receipt = dict(source_commit='c'*40)
        scope = self.root/'scope.json'
        with self.assertRaises(FileNotFoundError):
            owner.probe_policy(reader,args,receipt,self.root)
        policy = dict(schema='coded.desktop.local-no-submit.v1', channel='beta',
                      archive_sha256=SHA, uid=owner.os.geteuid(), source_commit=receipt['source_commit'],
                      permitted='loopback-only', submit=False)
        scope.write_bytes(reader.canonical(policy))
        rules = owner.probe_policy(reader,args,receipt,self.root)
        self.assertEqual(rules['CODED_ANT_V3_LIVE_SUBMIT'], '0')
        self.assertEqual(rules['POOL'], '127.0.0.1:1')
        owner.check_run_policy(rules, {'CODED_ANT_V3_LIVE_SUBMIT':'0'})
        for change in (dict(channel='latest'),dict(archive_sha256='b'*64),dict(uid=policy['uid']+1),
                       dict(source_commit='d'*40),dict(submit=True),dict(permitted='network')):
            scope.write_bytes(reader.canonical({**policy,**change}))
            with self.assertRaises(ValueError):
                owner.probe_policy(reader,args,receipt,self.root)
        with self.assertRaises(ValueError):
            owner.probe_policy(reader,owner.parse(ARGS),receipt,self.root)
        for values in ({}, {'CODED_ANT_V3_LIVE_SUBMIT':'1'}, {'CODED_ANT_V3_LIVE_SUBMIT':'0','POOL':'other'}):
            with self.assertRaises(ValueError):
                owner.check_run_policy(rules,values)

    def test_only_three_public_policies_normalized(self):
        # Model extraction modes without requiring the test process to own root files.
        real_lstat = Path.lstat
        def root_info(path):
            row = list(real_lstat(path))
            row[4] = 0
            return owner.os.stat_result(row)
        other = self.root/'regular'
        other.write_bytes(b'unchanged')
        other.chmod(0o644)
        with patch.object(Path, 'lstat', root_info):
            for mode in (0o400, 0o600, 0o444, 0o644):
                for name in stage.PUBLIC_POLICY:
                    p = self.root/name
                    p.touch()
                    p.chmod(mode)
                stage.prepare_public_access(self.root)
                for name in stage.PUBLIC_POLICY:
                    self.assertEqual((self.root/name).stat().st_mode & 0o777, 0o444)
                self.assertEqual(other.stat().st_mode & 0o777, 0o644)
            other.chmod(0o600)
            with self.assertRaises(ValueError):
                stage.prepare_public_access(self.root)
            self.assertEqual(other.stat().st_mode & 0o777, 0o600)
            other.chmod(0o644)
            policy = self.root/'work-authority-build-pins.json'
            for mode in (0o666, 0o700, 0o640):
                policy.chmod(mode)
                with self.assertRaises(ValueError):
                    stage.prepare_public_access(self.root)
                self.assertEqual(policy.stat().st_mode & 0o777, mode)
            policy.unlink()
            policy.symlink_to(other)
            with self.assertRaises(ValueError):
                stage.prepare_public_access(self.root)

    def test_exact_request(self):
        for ch in ('beta','latest'):
            self.assertEqual(stage.parse((ch+' '+SHA+'\n').encode()), (ch,SHA))
        for value in ('*', 'beta /tmp/no', 'beta '+SHA, 'latest '+SHA+'\nextra\n', 'beta '+'0'*64+'\n'):
            with self.assertRaises(ValueError):
                stage.parse(value.encode())

    def test_desktop_contract(self):
        for args,expect in [([],('auto',31)),(['--backend=hybrid'],('hybrid',31)),
                            (['-cuda'],('cuda',512)),(['-avx512','-cuda'],('hybrid',31)),
                            (['-cuda','-avx2','--threads','8'],('hybrid',8)),
                            (['-avx512','--threads','16'],('avx512',16))]:
            parsed = owner.parse(ARGS+args)
            self.assertEqual((parsed.backend,parsed.threads),expect)
        for n in (8,16,32):
            with patch.object(owner.os,'sched_getaffinity',return_value=set(range(n))):
                for k in (8,15,16,23,31,32):
                    self.assertEqual(owner.parse(ARGS+['--backend=hybrid','--threads',str(k)]).threads, min(k,n))
        for args in (['-cuda','--threads','8'], ['--threads','1025'], ['--threads','-1']):
            with self.assertRaises(ValueError):
                owner.parse(ARGS+args)

    def test_channel_drift_before_extract(self):
        reader = Mock()
        reader.channel_offer.return_value = dict(archive_sha256='e'*64)
        with self.assertRaises(ValueError):
            stage.stage(reader,self.root,'beta',SHA)
        reader.verified_download.assert_not_called()
        self.assertFalse((self.root/('beta-'+SHA)).exists())

    def test_stage_does_not_replace_predecessor(self):
        before = self.root/('beta-'+'d'*64)
        before.mkdir()
        (before/'protected').write_text('prior')
        reader = Mock()
        reader.channel_offer.return_value = dict(channel='beta',version='a',source_commit='e'*40,
                                                 archive_sha256=SHA,archive_size=129)
        reader.extract_install.side_effect = ValueError('bad download')
        with self.assertRaises(ValueError):
            stage.stage(reader,self.root,'beta',SHA)
        self.assertEqual((before/'protected').read_text(),'prior')
        self.assertFalse((self.root/('beta-'+SHA)).exists())

    def test_recheck_source_and_origin(self):
        args=owner.parse(ARGS)
        reader=Mock()
        offer=dict(channel='beta',archive_sha256=SHA,source_commit='f'*40,version='1')
        reader.channel_offer.return_value=offer
        receipt=dict(offer,root=str(self.root))
        reader.ORIGIN='test'
        reader.decode.return_value=offer
        owner.confirm(reader,args,self.root,receipt)
        for key in receipt:
            with self.assertRaises(ValueError):
                owner.confirm(reader,args,self.root,dict(receipt,**{key:'drift'}))
        reader.decode.return_value=dict(offer,channel='latest')
        with self.assertRaises(ValueError):
            owner.confirm(reader,args,self.root,receipt)

    def test_only_live_child_markers(self):
        log = self.root/'native'
        log.write_bytes(owner.COLD+b'\n')
        self.assertEqual(owner.stopped(self.root,'5',log,None),'cold')
        for raw in [b'',b'prefix '+owner.COLD,owner.COLD+b'\n'+owner.BANK,owner.BANK+b'\n'+owner.BANK]:
            log.write_bytes(raw)
            with self.assertRaises(ValueError):
                owner.stopped(self.root,'5',log,None)

    def test_bank_requires_empty_pending_and_unchanged_files(self):
        log=self.root/'native'
        log.write_bytes(owner.BANK+b'\n')
        state=self.root
        key='b'*64
        bank=state/'ant-v3-work-scopes-v1'
        scope=bank/key
        scope.mkdir(parents=True)
        nonce=state/'protocol-nonce-owner-v1'
        nonce.mkdir()
        raw=dict(schema='coded.ant-v3.work-bank-stop.v1',ready=True,scopeKey=key,rigNamespace=5,
                 readerVersion=3,pendingCandidates=0,inflight=False,stateResetAuthorized=False,
                 flatConversionAuthorized=False)
        for p,k in [(bank/'index.json','indexSha256'),(scope/'checkpoint.json','checkpointSha256'),
                    (scope/'cursor.json','cursorSha256')]:
            p.write_text(k)
            raw[k]=hashlib.sha256(p.read_bytes()).hexdigest()
        stop=state/'bank-stop-v1.json'
        stop.write_text(json.dumps(raw))
        self.assertEqual(owner.stopped(state,'5',log,None),'bank')
        with self.assertRaises(ValueError):
            owner.stopped(state,'5',log,(stop.stat().st_ino,stop.stat().st_ctime_ns))
        for k,v in [('pendingCandidates',1),('inflight',True),('rigNamespace',6),('scopeKey','..'),
                    ('ready',False),('stateResetAuthorized',True),('cursorSha256','d'*64)]:
            stop.write_text(json.dumps(dict(raw,**{k:v})))
            with self.assertRaises(ValueError):
                owner.stopped(state,'5',log,None)
        stop.write_text(json.dumps(raw))
        (nonce/'0.intent.json').touch()
        with self.assertRaises(ValueError):
            owner.stopped(state,'5',log,None)


if __name__ == '__main__':
    unittest.main()
