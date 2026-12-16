"""Exercise the actual Bash entry's offline argument handoff to the base runner."""
import os
from pathlib import Path
import subprocess
import unittest

SOURCE = (Path(__file__).resolve().parents[1] / "run.sh").read_text()
HANDOFF = SOURCE[SOURCE.index("coded_default_cpu_threads() {"):SOURCE.index("# Delegate to the last proven")]


class ThreadHandoff(unittest.TestCase):
    def forward(self, n, args, **env):
        script = '''set -Eeuo pipefail
nproc(){ echo "$N"; }
uname(){ echo "${OS_KIND:-Linux}"; }
''' + HANDOFF + '\nprintf "%s\\n" "$@"\n'
        run = subprocess.run(["bash", "-c", script, "--", *args],
            env=dict(PATH=os.environ["PATH"], N=str(n), **env),
            capture_output=True, check=True, text=True, timeout=5)
        return run.stdout.splitlines()

    def test_channels_share_cpu_widths(self):
        for channel in ("--latest", "--beta"):
            for options, limit in (([], 1024), (["-avx512"], 1024), (["-avx2"], 1024),
                                   (["--backend=hybrid"], 512), (["-avx2", "-cuda"], 512),
                                   (["-cuda", "-avx512"], 512)):
                args = [channel, *options]
                for n in (1, 8, 16, 32, 513, 2048):
                    self.assertEqual(self.forward(n, args), [*args, "--threads", str(max(1, min(n-1, limit)))])

    def test_no_override(self):
        for options in (["-cuda"], ["--backend=cuda"], ["-avx2","--threads","8"],
                        ["--backend=hybrid","-t","10"], ["-avx512","-cuda","--threads=7"], ["-15"]):
            self.assertEqual(self.forward(32, options), options)
        for option in (dict(OS_KIND="Darwin"), dict(CODED_RUNTIME_POLICY_MANAGED="1"),
                       dict(CODED_THREADS="7"), dict(THREADS="11")):
            self.assertEqual(self.forward(32, ["--beta"], **option), ["--beta"])


if __name__ == "__main__":
    unittest.main()
