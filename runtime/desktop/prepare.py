"""Build the fixed Linux receiver offline from a reviewed Git commit, without deployment."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

HERE = Path(__file__).resolve().parent
SOURCES = {
    **{x+'.py': 'release/hiveos/coded-miner/'+x+'.py' for x in
       ('core242_public_package', 'core244_public_package')},
    **{x+'.py': 'scripts/release/'+x+'.py' for x in
       ('linux_artifact_contract', 'core241_build_authority', 'core242_prebuild_authority',
        'core242_future_build_authority', 'core244_future_build_authority')},
}
def materialize(repository, directory):
    pins = json.loads((HERE/'readers.json').read_text())
    output = {}
    for name, path in SOURCES.items():
        raw = subprocess.check_output(['git', '-C', str(repository), 'show', pins['commit']+':'+path])
        if hashlib.sha256(raw).hexdigest() != pins['files'][name]:
            raise ValueError('reader changed')
        output[name] = raw
    for name in ('owner.py', 'stage.py', 'coded-miner-stage.socket', 'coded-miner-stage@.service', 'readers.json'):
        output[name] = (HERE/name).read_bytes()
    directory.mkdir(mode=0o700, exist_ok=False)
    hashes = []
    for name, raw in sorted(output.items()):
        (directory/name).write_bytes(raw)
        hashes.append(hashlib.sha256(raw).hexdigest()+'  '+name+'\n')
    (directory/'SHA256SUMS').write_text(''.join(hashes))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('miner_git', type=Path)
    parser.add_argument('out', type=Path)
    args = parser.parse_args()
    materialize(args.miner_git, args.out)
