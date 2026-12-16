"""One systemd connection. Only accept a channel and a pinned EP244 archive digest."""
import fcntl
import json
import os
from pathlib import Path
import re
import socket
import stat
import sys
import tempfile

TOOLS = Path('/opt/coded-miner/desktop-244')
STORE = Path('/var/lib/coded-miner-desktop')
PUBLIC_POLICY = {'p32-package-policy.json', 'p32-scorer-component-authority.json',
                 'work-authority-build-pins.json'}


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def parse(raw):
    match = re.fullmatch(rb'(beta|latest) ([0-9a-f]{64})\n', raw)
    require(match and match[2].strip(b'0'), 'invalid stage request')
    return match[1].decode(), match[2].decode()


def checked(reader, root, offer):
    proof = reader.open_public_package(root)
    proof.verify()
    record = reader.decode(reader.read(root.parent / reader.ORIGIN))
    require(all(record.get(k) == v for k, v in offer.items()), 'different origin')
    reader.audience(root, reader.decode(reader.read(root / 'release_manifest.json')))
    require(reader.channel_offer(reader._status(), offer['channel']) == offer, 'changed channel')
    return {**{k: offer[k] for k in ('channel', 'version', 'source_commit', 'archive_sha256')},
            'root': str(root)}


def stage(reader, store, channel, digest):
    reader.ancestry(store)
    lock = os.open(store / '.stage.lock', os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        offer = reader.channel_offer(reader._status(), channel)
        require(offer['archive_sha256'] == digest, 'changed offer')
        destination = store / (channel + '-' + digest)
        if not os.path.lexists(destination):
            download = reader.verified_download(channel, offer['source_commit'], offer['version'],
                                                digest, offer['archive_size'])
            # Download and verify before creating a generation. Never write into a running slot.
            with tempfile.TemporaryDirectory(prefix='.incoming-', dir=store) as tmp:
                candidate = Path(tmp) / 'new'
                candidate.mkdir(mode=0o700)
                reader.extract_install(candidate, download)
                root = candidate / 'coded-miner'
                # The public archive includes three root-readable manifest inputs. Expose read
                # access only for these already public bytes. No file receives extra write bits.
                for path in root.rglob('*'):
                    info = path.lstat()
                    require(info.st_uid == 0 and not info.st_mode & 0o7022 and
                            (stat.S_ISDIR(info.st_mode) or stat.S_ISREG(info.st_mode)), 'unsafe member')
                    if path.relative_to(root).as_posix() in PUBLIC_POLICY and stat.S_IMODE(info.st_mode) == 0o400:
                        path.chmod(0o444)
                checked(reader, root, offer)
                candidate.chmod(0o755)
                os.rename(candidate, destination)
                fd = os.open(store, os.O_DIRECTORY | os.O_RDONLY)
                try:
                    os.fsync(fd)
                finally:
                    os.close(fd)
        return checked(reader, destination / 'coded-miner', offer)
    finally:
        os.close(lock)


def main():
    require(os.geteuid() == 0 and sys.flags.isolated and Path(__file__).resolve().parent == TOOLS,
            'installed receiver only')
    sys.path.insert(0, str(TOOLS))
    import core244_public_package as reader
    reader.ancestry(TOOLS)
    with socket.socket(fileno=0) as conn:
        conn.settimeout(4)
        buf = b''
        while len(buf) < 80:
            part = conn.recv(80 - len(buf))
            if not part:
                break
            buf += part
        channel, digest = parse(buf)
        result = stage(reader, STORE, channel, digest)
        conn.sendall(json.dumps(result, sort_keys=True, separators=(',', ':')).encode() + b'\n')


if __name__ == '__main__':
    main()
