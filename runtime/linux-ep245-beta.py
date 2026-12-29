"""Protected EP245 Linux CLI and updater for a root-owned installation."""
import argparse
import contextlib
import fcntl
import hashlib
import io
import json
import os
from pathlib import Path
import re
import secrets
import signal
import stat
import subprocess
import sys
import tarfile
import tempfile
import time

POOL = 'pool.codedonqubic.com:7777'
API = 'https://api.codedonqubic.com'
# This immutable release is only the verifier distribution. Mining always
# needs a separate live channel read, authenticated download and install.
READER_URL = 'https://github.com/CodedOnQubic/coded-miner-release/releases/download/v1.0-ant-v3-unified-beta-546576f6f99981a387be1d3d3b8989c767c0a709-20261228T142400Z/coded-miner-beta-latest.tar.gz'
READER_SHA = '3d88960f6d6c218d34e02afc19a60b86d3cef74b5db48e7c2aab15079dd8fd9e'
READER_SIZE = 29337359
READERS = frozenset((
    'ant_v3_owner', 'core241_build_authority', 'core242_future_build_authority', 'core242_prebuild_authority',
    'core242_public_package', 'core243_public_package', 'core244_public_package',
    'core245_public_package', 'core245_future_build_authority', 'ep245_geometry',
    'linux_artifact_contract', 'official_build_guard',
))
COLD = b'[RUNTIME] ANT_V3_COLD_STOP ready=1 work_started=0 handoff_receipt=0'
BANK = b'[RUNTIME] ANT_V3_WORK_BANK_STOP ready=1 same_layout_only=1 flat_conversion=0'
RECOVERY = tuple(
    b'[RUNTIME] ANT_V3_' + kind + b'_STOP recovery_required=1 bank_stop_ready=0 handoff_receipt=0 work_granted=0'
    for kind in (b'NONCE_RESERVATION', b'NONCE_ADMISSION', b'SELECTION_WAIT')
)
STOP_SIGNALS = (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)
POLL_SECONDS = 60


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def parse(argv):
    parser = argparse.ArgumentParser(allow_abbrev=False)
    channel = parser.add_mutually_exclusive_group()
    channel.add_argument('--beta', '-beta', action='store_true')
    channel.add_argument('--latest', '-latest', action='store_true')
    cpu = parser.add_mutually_exclusive_group()
    cpu.add_argument('-avx2', '--avx2', dest='cpu', action='store_const', const='avx2')
    cpu.add_argument('-avx512', '--avx512', dest='cpu', action='store_const', const='avx512')
    cpu.add_argument('-auto', '--auto', action='store_true')
    parser.add_argument('-cuda', '--cuda', action='store_true')
    parser.add_argument('--backend', choices=['hybrid'])
    parser.add_argument('--threads', type=int)
    args = parser.parse_args(argv)
    inherited = next((os.environ[name] for name in ('CODED_BETA_REQUESTED','CODED_BETA','BETA')
                      if os.environ.get(name)), '')
    opted_in = args.beta or (not args.latest and inherited in ('1','yes','true','beta'))
    args.channel = 'beta' if opted_in else 'latest'
    require(not (args.backend and (args.cpu or args.cuda or args.auto)) and
            not (args.auto and args.cuda), 'conflicting backend options')
    args.backend = args.backend or ('hybrid' if args.cpu and args.cuda else
                                   'cuda' if args.cuda else args.cpu or 'auto')
    if args.backend == 'cuda':
        require(args.threads is None, 'CUDA width is set by the package')
        args.threads = 128
    else:
        ceiling = min(len(os.sched_getaffinity(0)), 512 if args.backend == 'hybrid' else 1024)
        require(ceiling > 0 and (args.threads is None or 1 <= args.threads <= ceiling),
                'invalid or unavailable CPU width')
        args.threads = args.threads or max(1, ceiling - 1)
    return args


def private(path):
    path.mkdir(exist_ok=True, mode=0o700)
    for node in (path, *path.parents):
        info = node.lstat()
        require(stat.S_ISDIR(info.st_mode) and info.st_uid == 0 and not info.st_mode & 0o022,
                'unsafe CLI directory: ' + str(node))
    return path


def unpack_readers(packet, directory):
    require(len(packet) == READER_SIZE and hashlib.sha256(packet).hexdigest() == READER_SHA,
            'official reader archive digest mismatch')
    selected = {'coded-miner/' + name + '.py': name for name in READERS}
    seen = set()
    with tarfile.open(fileobj=io.BytesIO(packet), mode='r:gz') as archive:
        for member in archive:
            name = selected.get(member.name)
            if name is None:
                continue
            require(name not in seen and member.isfile() and 0 < member.size <= 131072, 'unsafe reader member')
            seen.add(name)
            with (directory/(name + '.py')).open('xb') as output:
                output.write(archive.extractfile(member).read())
    require(seen == READERS, 'incomplete verifier distribution')


def readers(directory):
    seconds = min(300, 15 + (READER_SIZE + 131071) // 131072)
    packet = subprocess.check_output(['/usr/bin/curl', '--disable', '--proto', '=https',
                                      '--proto-redir', '=https', '--location', '--max-redirs', '4',
                                      '--fail', '--silent', '--show-error', '--proxy', '', '--noproxy', '*',
                                      '--connect-timeout', '5', '--max-time', str(seconds),
                                      '--max-filesize', str(READER_SIZE), READER_URL],
                                     timeout=seconds + 5, env={'PATH': '/usr/bin:/bin', 'LC_ALL': 'C'})
    unpack_readers(packet, directory)
    require(not READERS.intersection(sys.modules), 'unexpected preloaded verifier')
    sys.path.insert(0, str(directory))
    import core245_public_package as reader
    require(Path(reader.__file__).parent == directory, 'unexpected installer reader')
    import ant_v3_owner
    require(Path(ant_v3_owner.__file__).parent == directory, 'unexpected nonce reader')
    return reader


def native_command(values, cmd):
    require(values.get('CODED_EP245_PROFILE_BOUND') == '1', 'missing EP245 geometry')
    if values['BACKEND'] == 'cuda':
        require(values['THREADS'] == '128' and 'CODED_EP245_CPU_MASK' not in values, 'CUDA width')
        return cmd
    width = int(values['CODED_HYBRID_CPU_WORKERS'] if values['BACKEND'] == 'hybrid' else values['THREADS'])
    cpus = sorted(os.sched_getaffinity(0))[:width]
    mask = ','.join(map(str, cpus))
    require(width > 0 and len(cpus) == width and mask == values.get('CODED_EP245_CPU_MASK'),
            'CPU affinity changed')
    return ['/usr/bin/taskset', '--cpu-list', mask, *cmd]


@contextlib.contextmanager
def singleton(path):
    fd = os.open(path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        info = os.fstat(fd)
        require(stat.S_ISREG(info.st_mode) and info.st_uid == 0 and info.st_nlink == 1
                and not info.st_mode & 0o022, 'unsafe CLI owner lock')
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield
    finally:
        os.close(fd)


def select(reader, requested, current=None):
    """Follow a global promotion only on the publisher's matching tombstone."""
    require(requested in ('beta', 'latest'), 'unknown channel')
    status = reader._status()
    if requested == 'latest' or status.get('beta') is not None:
        return reader.channel_offer(status, requested)
    disabled = status.get('beta_disabled')
    require('beta' in status and type(disabled) is dict and disabled.get('disabled') is True
            and disabled.get('reason') == 'native2_global_beta_promoted_to_latest',
            'no confirmed global promotion')
    latest = reader.channel_offer(status, 'latest')
    require(disabled.get('commit') == latest['source_commit']
            and disabled.get('beta_version') == disabled.get('public_version') == latest['version'],
            'different promotion identity')
    if current is not None:
        require(current.get('channel') == 'beta' and dict(current, channel='latest') == latest,
                'different archive at promotion')
    return latest


def retained_history(state, namespace):
    return _history(state, namespace, False)


def _history(state, namespace, reservation_exit):
    """Bind old reservations without consuming them or granting a recovery."""
    from ant_v3_owner import _bounded_names, _directory, _recoverable_nonce_intent, _regular
    root, identity = _directory(state/'protocol-nonce-owner-v1')
    require(not os.path.lexists(state/'layout-transition.pending.json'), 'layout change pending')
    pins = {}
    pending = 0

    def read(path):
        data, key = _regular(path)
        pins[path.name] = (key, hashlib.sha256(data).digest())
        return data

    names = _bounded_names(root)
    for name in sorted(names):
        if re.fullmatch(r'[0-9a-f]{64}\.intent\.json', name):
            _, before, _ = _recoverable_nonce_intent(root, name, int(namespace), read)
            if before['domain']['epoch'] == 245 and reservation_exit:
                pending += 1
                require(pending == 1, 'multiple current reservations')
            else:
                require(before['domain']['epoch'] < 245, 'current or future reservation pending')
        else:
            require(name in ('.allocator.lock', 'inventory.json', 'enrollment.json')
                    or re.fullmatch(r'[0-9a-f]{64}\.json', name), 'unknown or pending reservation file')
    require(identity == _directory(root)[1] and set(names) == set(_bounded_names(root)),
            'nonce owner changed')
    return identity, pins


def stage(reader, store, offer):
    channel = offer['channel']
    require(channel in ('beta', 'latest') and re.fullmatch('[a-f0-9]{64}', offer['archive_sha256']),
            'invalid install key')
    destination = store / (channel + '-' + offer['archive_sha256'])
    if not os.path.lexists(destination):
        download = reader.verified_download(channel, offer['source_commit'], offer['version'],
                                            offer['archive_sha256'], offer['archive_size'])
        with tempfile.TemporaryDirectory(prefix='.incoming-', dir=store) as tmp:
            candidate = Path(tmp)/'new'
            candidate.mkdir(mode=0o700)
            reader.extract_install(candidate, download)
            verify(reader, candidate/'coded-miner', offer)
            os.rename(candidate, destination)
            fd = os.open(store, os.O_DIRECTORY | os.O_RDONLY)
            try:
                os.fsync(fd)
            finally:
                os.close(fd)
    return verify(reader, destination/'coded-miner', offer)


def verify(reader, root, offer):
    installed = reader.open_public_package(root)
    origin = reader.decode(reader.read(root.parent / reader.ORIGIN))
    require(installed.verify() and all(origin.get(key) == value for key, value in offer.items()),
            'different protected install offer')
    require(reader.channel_offer(reader._status(), offer['channel']) == offer, 'published offer changed')
    return root


def unused_install(state):
    """Only a newly enrolled, unopened state may follow an identical archive after COLD_STOP."""
    from ant_v3_owner import _bounded_names, _directory, _regular
    state, owner = _directory(state)
    nonce = 'protocol-nonce-owner-v1'
    layout = 'runtime-layout-v1.json'
    transitions = 'layout-transitions'
    required = {'.runtime-mode.lock', 'public-runtime-identity-v1.json', nonce, layout, transitions}
    files = _bounded_names(state)
    if not required <= files <= required | {'hybrid-authority.lock'}:
        return None
    root, allocator = _directory(state/nonce)
    allowed = {'.allocator.lock', 'enrollment.json', 'inventory.json'}
    if _bounded_names(root) != allowed:
        return None
    report = json.loads(_regular(root/'inventory.json')[0]).get('inventoryReport', {})
    if (report.get('originals') != [] or report.get('provisionalDomains') != {}
            or report.get('localAdmissionBlockers') != [] or report.get('modeRoots') != [str(state)]):
        return None
    originals = files & {layout, 'hybrid-authority.lock'}
    snapshots = {name: _regular(state/name)[0] for name in originals}
    hashes = {name: hashlib.sha256(raw).hexdigest() for name, raw in snapshots.items()}
    mapping = {name: [None, digest] for name, digest in hashes.items()}
    key = hashlib.sha256((json.dumps(mapping, sort_keys=True, indent=2) + '\n').encode()).hexdigest()
    tree, tid = _directory(state/transitions)
    if _bounded_names(tree) != {key}:
        return None
    archive, aid = _directory(tree/key)
    saved = {'completed.json', *(name+'.after' for name in originals)}
    if _bounded_names(archive) != saved:
        return None
    receipt = dict(schema='coded.ant-v3.layout-transition.v1', id=key,
                   files={name: dict(before=None, after=digest) for name, digest in hashes.items()})
    if _regular(archive/'completed.json')[0] != (json.dumps(receipt, sort_keys=True) + '\n').encode():
        return None
    if any(_regular(archive/(name+'.after'))[0] != content for name, content in snapshots.items()):
        return None
    pins = {}
    for folder, names in ((state, files - {nonce, transitions}), (root, allowed), (archive, saved)):
        for name in sorted(names):
            data, ident = _regular(folder/name, empty=name in ('.runtime-mode.lock', '.allocator.lock'))
            pins[name] = (ident, hashlib.sha256(data).digest())
    require(_bounded_names(state) == files and _bounded_names(root) == allowed
            and _directory(state)[1] == owner and _directory(root)[1] == allocator, 'enrollment changed')
    require(_bounded_names(tree) == {key} and _bounded_names(archive) == saved
            and _directory(tree)[1] == tid and _directory(archive)[1] == aid, 'initial layout changed')
    return owner, allocator, tid, aid, pins


def update_stop(result, state, opening, offer, fresh):
    if result == 'bank':
        return
    require(result == 'cold' and opening is not None and offer['channel'] == 'beta'
            and fresh == dict(offer, channel='latest') and unused_install(state) == opening,
            'automatic update requires a complete native bank stop')


def recovery_exit(state, namespace, marker, previous, fd):
    # Manual shutdown only, still inside both owner locks after child exit.
    # No update, layout change, CAS, receipt or work follows this result.
    from ant_v3_owner import _lock_identity, _regular
    require(type(fd) is int and fd >= 3, 'manual stop under lease required')
    def snapshot():
        owner = _lock_identity(state, fd)
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        bank = state/'bank-stop-v1.json'
        if os.path.lexists(bank):
            _regular(bank, 65536)
            current = bank.lstat()
            require((current.st_ino, current.st_ctime_ns) == previous, 'unexpected bank receipt')
        else:
            require(previous is None, 'lost bank receipt')
        history = _history(state, namespace, marker == RECOVERY[0])
        root = state/'protocol-nonce-owner-v1'
        files = tuple(_regular(root/name, empty=name == '.allocator.lock')
                      for name in ('.allocator.lock', 'inventory.json', 'enrollment.json'))
        return owner, history, files
    lock = state/'protocol-nonce-owner-v1'/'.allocator.lock'
    allocator = os.open(lock, os.O_RDWR | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        fcntl.flock(allocator, fcntl.LOCK_EX | fcntl.LOCK_NB)
        require(os.path.samestat(os.fstat(allocator), lock.lstat())
                and snapshot() == snapshot()
                and os.path.samestat(os.fstat(allocator), lock.lstat()), 'changed recovery state')
    finally:
        os.close(allocator)
    return 'recovery_required'


def stopped(state, namespace, log, previous, *, manual_fd=None):
    with log.open('rb') as stream:
        stream.seek(max(0, log.stat().st_size - 65536))
        rows = stream.read().splitlines()
    markers = [line for line in rows if line in (BANK, COLD) + RECOVERY
               or line.startswith(b'[RUNTIME] ANT_V3_NONCE_ROTATION_STOP ')]
    require(len(markers) == 1, 'one native stop required')
    if markers[0] in RECOVERY:
        return recovery_exit(state, namespace, markers[0], previous, manual_fd)
    require(markers[0] in (COLD, BANK), 'unsupported native stop')
    if markers[0] == COLD:
        return 'cold'
    receipt = state / 'bank-stop-v1.json'
    require((receipt.stat().st_ino, receipt.stat().st_ctime_ns) != previous, 'unchanged stop receipt')
    info = receipt.lstat()
    require(stat.S_ISREG(info.st_mode) and info.st_nlink == 1 and info.st_uid == os.geteuid()
            and not info.st_mode & 0o022 and receipt.resolve(strict=True) == receipt, 'unsafe stop receipt')
    doc = json.loads(receipt.read_bytes())
    require(doc.get('schema') == 'coded.ant-v3.work-bank-stop.v1' and doc.get('ready') is True
            and type(doc.get('readerVersion')) is int and doc['readerVersion'] == 3
            and doc.get('stateResetAuthorized') is False and doc.get('flatConversionAuthorized') is False
            and doc.get('inflight') is False and type(doc.get('pendingCandidates')) is int
            and doc['pendingCandidates'] == 0 and type(doc.get('rigNamespace')) is int
            and str(doc['rigNamespace']) == namespace and re.fullmatch('[a-f0-9]{64}', doc['scopeKey']),
            'invalid stop evidence')
    bank = state / 'ant-v3-work-scopes-v1'
    scope = bank / doc['scopeKey']
    for path, key in [(bank/'index.json', 'indexSha256'), (scope/'cursor.json', 'cursorSha256'),
                      (scope/'checkpoint.json', 'checkpointSha256')]:
        require(path.resolve(strict=True) == path and hashlib.sha256(path.read_bytes()).hexdigest() == doc[key],
                'changed progress')
    retained_history(state, namespace)
    return 'bank'


@contextlib.contextmanager
def lease(state):
    fd = os.open(state/'.runtime-mode.lock', os.O_RDWR | os.O_NOFOLLOW)
    try:
        if fd != 207:
            require(not os.path.lexists('/proc/self/fd/207'), 'reserved fd busy')
            os.dup2(fd, 207, inheritable=False)
            os.close(fd)
            fd = 207
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield fd
        require(os.path.samestat(os.fstat(fd), (state/'.runtime-mode.lock').lstat()), 'lease changed')
    finally:
        os.close(fd)


def launch(reader, root, args, offer, state, logs, stopping, store):
    run_id = 'PUBLIC_linux_' + secrets.token_hex(12)
    wallet, worker = os.environ['WALLET'], os.environ['WORKER']
    env = dict(PATH='/usr/bin:/bin', LC_ALL='C', HOME=os.environ['HOME'],
               PYTHONDONTWRITEBYTECODE='1', WALLET=wallet, WORKER=worker,
               CODED_WORKER_NAME=worker, CODED_WORKER=worker, CODED_DEVICE_ID=worker,
               POOL=POOL, CODED_POOL=POOL, CODED_POOL_API_BASE=API, CODED_POOL_API_URL=API,
               CODED_PLATFORM='linux-amd64', CODED_ARCHITECTURE='x86_64',
               CODED_BACKEND_PLATFORM='linux-amd64', CODED_RUN_ID=run_id,
               CODED_PUBLIC_THREADS_EXPLICIT='1', CODED_PUBLIC_CPU_REQUEST=args.cpu or 'auto',
               CODED_RELEASE_CHANNEL=offer['channel'], CODED_SOURCE_COMMIT=offer['source_commit'],
               CODED_RELEASE_VERSION=offer['version'], CODED_ARCHIVE_SHA256=offer['archive_sha256'],
               CODED_ANALYTICS='YES', CODED_ANALYTICS_ENABLED='1',
               CODED_ANALYTICS2_REQUIRE_PROCESS_OWNER='YES',
               CODED_ANALYTICS2_REQUIRE_PID_ELF='YES', CODED_ANALYTICS2_REQUIRE_NATIVE_FRAME='YES')
    log = logs / (run_id + '.log')
    stop = state/'bank-stop-v1.json'
    previous = (stop.stat().st_ino, stop.stat().st_ctime_ns) if stop.exists() else None
    with tempfile.TemporaryDirectory(prefix='.activate-', dir=state.parent) as tmp:
        temp = Path(tmp)
        runtime = ['/usr/bin/python3', '-B', str(root/'linux_v1306_runtime.py'), '--root', str(root),
                   '--state', str(state), '--activation-out', str(temp/'activation')]
        subprocess.run(runtime + ['--prepare-fresh', '--prepared-out', str(temp/'prepared'),
                                  '--backend', args.backend, '--threads', str(args.threads)],
                       check=True, env=env, cwd=root, stdin=subprocess.DEVNULL, timeout=45)
        with lease(state) as fd:
            subprocess.run(runtime + ['--verify-prepared', str(temp/'prepared'), '--lease-fd', str(fd)],
                           check=True, env=env, cwd=root, stdin=subprocess.DEVNULL,
                           stdout=subprocess.DEVNULL, pass_fds=(fd,), timeout=45)
            data = json.loads((temp/'prepared').read_bytes())
            values = data['values']
            require(data['handoff'] is None and values['CODED_SOURCE_COMMIT'] == offer['source_commit']
                    and values['CODED_RELEASE_CHANNEL'] == offer['channel'] and values['CODED_ANT_V3_LIVE_SUBMIT'] == '1',
                    'different or unqualified runtime activation')
            exe = Path(values['MINER_EXE'])
            require(exe.parent == root and exe.is_file() and not exe.is_symlink(),
                    'invalid installed executable')
            verify(reader, root, offer)
            if stopping:
                return None
            namespace = values['CODED_BPP9000_NONCE_NAMESPACE_SLOT']
            runtime_env = dict(env, **values)
            runtime_env.update(CODED_RIG_ID=namespace, CODED_BACKEND=values['BACKEND'],
                               CODED_KERNEL_BACKEND=values['BACKEND'],
                               CODED_SELECTED_BACKEND=values['BACKEND'],
                               CODED_RUN_LOG=str(log), RUN_LOG=str(log), CODED_LOG_FILE=str(log),
                               CODED_MINER_BINARY=str(exe))
            cmd = [str(exe), '--pool', POOL, '--worker', worker, '--wallet', wallet,
                   '--threads', values['THREADS']]
            opening = unused_install(state)
            with log.open('xb') as raw:
                native = subprocess.Popen(native_command(values, cmd), cwd=root, env=runtime_env, stdin=subprocess.DEVNULL,
                                          stdout=raw, stderr=subprocess.STDOUT, pass_fds=(fd,),
                                          start_new_session=True)
                observers = []
                sent_stop = manual = False
                next_poll = time.monotonic() + POLL_SECONDS
                pending = None
                try:
                    side_env = dict(runtime_env, CODED_MINER_PID=str(native.pid),
                                    CODED_RUNTIME_PROCESS_ID=str(native.pid),
                                    CODED_RUNTIME_SIDECAR_PARENT_PID=str(os.getpid()))
                    observers = [
                        subprocess.Popen(['/usr/bin/python3', '-B', str(root/'coded-runtime-sidecar.py')],
                                         cwd=root, env=side_env, stdin=subprocess.DEVNULL,
                                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                         start_new_session=True),
                    ]
                    observers.append(
                        subprocess.Popen(['/usr/bin/python3', '-B', str(root/'coded-public-console.py'),
                                          str(log), str(native.pid)], cwd=root, env=side_env,
                                         stdin=subprocess.DEVNULL, start_new_session=True)
                    )
                    while native.poll() is None:
                        if not sent_stop and (stopping or pending):
                            manual = bool(stopping) and pending is None
                            native.terminate()
                            sent_stop = True
                        if not sent_stop and time.monotonic() >= next_poll:
                            next_poll = time.monotonic() + POLL_SECONDS
                            try:
                                fresh = select(reader, offer['channel'], offer)
                                if fresh != offer:
                                    next_root = stage(reader, store, fresh)
                                    history = retained_history(state, namespace)
                                    pending = (next_root, fresh, history)
                            except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
                                print('CODED update held: ' + str(error), file=sys.stderr, flush=True)
                        time.sleep(.2)
                finally:
                    if native.poll() is None:
                        if not sent_stop:
                            native.terminate()
                        native.wait()
                    for child in reversed(observers):
                        if child.poll() is None:
                            child.terminate()
                        child.wait()
            require(sent_stop and native.returncode == 0, 'unconfirmed native shutdown; previous state retained')
            result = stopped(state, namespace, log, previous, manual_fd=fd if manual else None)
            if result == 'recovery_required':
                require(manual and stopping and pending is None, 'recovery exit cannot update')
                print('CODED stopped. Same worker and slot require fresh authenticated recovery.', flush=True)
                return None
            if pending and not stopping:
                next_root, fresh, history = pending
                update_stop(result, state, opening, offer, fresh)
                require(retained_history(state, namespace) == history, 'prior reservation changed')
                verify(reader, next_root, fresh)
                return next_root, fresh
            return None


def main():
    args = parse(sys.argv[1:])
    require(sys.platform == 'linux' and os.uname().machine == 'x86_64' and os.geteuid() == 0
            and sys.flags.isolated, 'EP245 Linux requires a root-owned x86-64 install')
    require(re.fullmatch(r'[A-Z]{60}', os.environ.get('WALLET', '')), 'Qubic wallet required')
    worker = os.environ.get('WORKER', '')
    require(re.fullmatch(r'[A-Za-z0-9_.-]{1,64}', worker) and worker not in ('.','..'),
            'valid worker name required')
    os.umask(0o077)
    home = Path(os.environ['HOME'])
    require(home.is_absolute(), 'absolute home required')
    override = os.environ.get('CODED_BASE_DIR')
    public = private(Path(override)) if override else private(private(home/'.coded-miner')/'public')
    base = private(public/worker)
    stopping = []
    for sig in STOP_SIGNALS:
        signal.signal(sig, lambda *_: stopping.append(True))
    # Share the previous generation's lock so an old launcher cannot overlap.
    with singleton(base/'.ep244-launch.lock'), tempfile.TemporaryDirectory(prefix='.ep245-readers-', dir=base) as tmp:
        reader = readers(Path(tmp))
        state, logs, store = (private(base/name) for name in ('ant-v3','logs','verified-beta'))
        current = select(reader, args.channel)
        root = stage(reader, store, current)
        while not stopping:
            print(f'CODED Linux {current["channel"]} {current["source_commit"]} | {args.backend} | {worker}', flush=True)
            selected = launch(reader, root, args, current, state, logs, stopping, store)
            if selected is None:
                break
            root, current = selected


if __name__ == '__main__':
    try:
        main()
    except Exception as error:
        print('CODED Linux held: ' + str(error), file=sys.stderr)
        raise SystemExit(75)
