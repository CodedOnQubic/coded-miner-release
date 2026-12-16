"""Exercise the actual rendered shell path without contacting a pool or starting a miner."""
import hashlib
import json
import os
from pathlib import Path
import runpy
import subprocess
import tempfile
import unittest

PATCH = Path(__file__).resolve().parents[1] / 'runtime/run-v5-patch.py'
DATA = b'fixture archive'
NAME = 'coded-miner-beta-latest.tar.gz'


def offer(channel, tag='a'):
    commit = tag * 40
    version = 'v1-' + commit + '-qa'
    asset = dict(ok=True, status='published', name=NAME, size=len(DATA), commit=commit,
                 sha256=hashlib.sha256(DATA).hexdigest(), version=version)
    return dict(core_profile=243, channel=channel, commit=commit, version=version,
                release_profile='anthill-v1306-unified-beta', assets=dict(linux=asset))


class LinuxChannels(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        runner = runpy.run_path(str(PATCH))['self_test']()
        shared = runner[runner.index('coded_public_select_release() {'):
                        runner.index('# M1091V50H fallback continues')]
        delegate = next(line for line in runner.splitlines() if
                        line.startswith('coded_m1091v51p_effective_release_line() { coded_public'))
        cls.script = '''
set -euo pipefail
uname(){ echo Linux; }
curl(){ printf '%s' "$FEED"; return "$CURL_STATUS"; }
coded_m1091v50h_beta_requested(){ return 1; }
coded_m1091v51c_print_effective_status(){ :; }
''' + shared + delegate + '''
PLATFORM=linux-amd64
echo "$CODED_BETA_REQUESTED|$coded_linux_initial_offer"
coded_linux_archive_matches "$FILE" "$archive_sha" "$archive_size" || exit 69
FEED="$NEXT"
coded_m1091v51p_effective_release_line || exit 69
'''

    def setUp(self):
        self.feed = dict(beta=offer('beta'), linux_latest=offer('latest', 'b'),
                         public_latest=dict(version='legacy', commit='abcdef0'))

    def run_case(self, expected, arg='--beta', next_feed=None, payload=DATA, error=0):
        status = self.feed if isinstance(self.feed, str) else json.dumps(self.feed)
        with tempfile.NamedTemporaryFile() as f:
            f.write(payload)
            f.flush()
            env = dict(PATH=os.environ['PATH'], FILE=f.name, FEED=status, CURL_STATUS=str(error),
                       NEXT=status if next_feed is None else json.dumps(next_feed))
            r = subprocess.run(['bash', '-c', self.script, '--', arg], env=env, text=True,
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=5)
        if expected is None:
            self.assertEqual(r.returncode, 69, r)
            return
        self.assertEqual(r.returncode, 0, r.stderr)
        first, later = r.stdout.strip().splitlines()
        pref, initial = first.split('|', 1)
        self.assertEqual(pref, str(int(arg == '--beta')))
        for result, wanted in zip((initial, later), expected):
            item = wanted['assets']['linux']
            self.assertEqual(result.split('|'), [
                wanted['channel'], wanted['version'], wanted['commit'], NAME,
                'https://github.com/CodedOnQubic/coded-miner-release/releases/download/'
                + wanted['version'] + '/' + NAME, item['sha256'], str(item['size'])])

    def test_latest_ignores_beta(self):
        self.run_case([self.feed['linux_latest']] * 2, '--latest')

    def test_promoted_restarts_on_latest_then_returns_to_beta(self):
        promoted = dict(self.feed, linux_latest=offer('latest'),
                        beta_disabled=dict(disabled=True, commit='a' * 40))
        self.run_case([self.feed['beta'], promoted['linux_latest']], next_feed=promoted)
        self.feed = promoted
        new = dict(beta=offer('beta', 'c'), linux_latest=offer('latest'))
        self.run_case([promoted['linux_latest'], new['beta']], next_feed=new)

    def test_absence_pending_and_distinct_withdrawal(self):
        for beta in (None, dict(offer('beta'), assets={}),
                     dict(offer('beta'), assets={'linux': dict(ok=False, status='pending')})):
            self.feed['beta'] = beta
            self.run_case([self.feed['linux_latest']] * 2)
        self.feed.update(beta=offer('beta'), beta_disabled=dict(disabled=True, commit='a' * 40))
        self.run_case([self.feed['linux_latest']] * 2)

    def test_no_downgrade(self):
        for corrupt in (dict(ok=False, status='failed'), dict(ok=False, status='pending'),
                        dict(size=True), dict(commit='b'*40), dict(sha256='0'*64), dict(name='wrong')):
            self.feed['beta'] = offer('beta')
            self.feed['beta']['assets']['linux'].update(corrupt)
            self.run_case(None)
        self.feed['beta'] = None
        self.feed['linux_latest']['core_profile'] = 242
        self.run_case(None)
        del self.feed['linux_latest']
        self.run_case(None)

    def test_invalid_fetch_and_archive(self):
        self.run_case(None, payload=b'x' * len(DATA))
        self.run_case(None, payload=b'')
        self.run_case(None, error=28)
        self.run_case(None, next_feed={})
        self.feed = 'malformed'
        self.run_case(None)


if __name__ == '__main__':
    unittest.main()
