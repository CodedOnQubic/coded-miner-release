"""Protected EP244 Linux Beta CLI and updater for a root-owned installation."""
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
INSTALLER = 'https://www.codedonqubic.com/api/pool/hiveos/coded-miner-latest.tar.gz'
INSTALLER_SHA = '18bf86f2045d30f72ba3b034f3edea1a616eb224f06adc5c9805efbab61d51a7'
COLD = b'[RUNTIME] ANT_V3_COLD_STOP ready=1 work_started=0 handoff_receipt=0'
BANK = b'[RUNTIME] ANT_V3_WORK_BANK_STOP ready=1 same_layout_only=1 flat_conversion=0'
STOP_SIGNALS = (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)
POLL_SECONDS = 60


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def parse(argv):
    parser = argparse.ArgumentParser(allow_abbrev=False)
    parser.add_argument('--beta', '-beta', action='store_true', required=False)
    cpu = parser.add_mutually_exclusive_group()
    cpu.add_argument('-avx2', '--avx2', dest='cpu', action='store_const', const='avx2')
    cpu.add_argument('-avx512', '--avx512', dest='cpu', action='store_const', const='avx512')
    cpu.add_argument('-auto', '--auto', action='store_true')
    parser.add_argument('-cuda', '--cuda', action='store_true')
    parser.add_argument('--backend', choices=['hybrid'])
    parser.add_argument('--threads', type=int)
    parser.add_argument('--provision', action='store_true')
    args = parser.parse_args(argv)
    inherited = next((os.environ[name] for name in ('CODED_BETA_REQUESTED','CODED_BETA','BETA')
                      if os.environ.get(name)), '')
    require(args.beta or inherited in ('1','yes','true','beta'), 'explicit Beta selection required')
    require(not (args.backend and (args.cpu or args.cuda or args.auto)) and
            not (args.auto and args.cuda), 'conflicting backend options')
    args.backend = args.backend or ('hybrid' if args.cpu and args.cuda else
                                   'cuda' if args.cuda else args.cpu or 'auto')
    if args.backend == 'cuda':
        require(args.threads is None, 'CUDA width is set by the package')
        args.threads = 512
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


def readers(directory):
    packet = subprocess.check_output(['/usr/bin/curl', '--disable', '--proto', '=https',
                                      '--fail', '--silent', '--show-error', '--max-time', '20',
                                      '--max-filesize', '131072', INSTALLER],
                                     timeout=22)
    require(hashlib.sha256(packet).hexdigest() == INSTALLER_SHA, 'official installer digest mismatch')
    prefix = 'coded-miner/stock-hive-bootstrap/'
    seen = set()
    with tarfile.open(fileobj=io.BytesIO(packet), mode='r:gz') as archive:
        for member in archive:
            if not member.name.startswith(prefix):
                continue
            name = member.name[len(prefix):]
            if not re.fullmatch(r'[A-Za-z0-9_]+[.]py', name):
                continue
            require(name not in seen and member.isfile() and member.size <= 131072, 'unsafe reader member')
            seen.add(name)
            with (directory/name).open('xb') as output:
                output.write(archive.extractfile(member).read())
    sys.path.insert(0, str(directory))
    import core244_public_package as reader
    require(Path(reader.__file__).parent == directory, 'unexpected installer reader')
    return reader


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


def stage(reader, store, offer):
    destination = store / ('beta-' + offer['archive_sha256'])
    if not os.path.lexists(destination):
        download = reader.verified_download('beta', offer['source_commit'], offer['version'],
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
    require(reader.channel_offer(reader._status(), 'beta') == offer, 'published offer changed')
    return root


def stopped(state, namespace, log, previous):
    with log.open('rb') as stream:
        stream.seek(max(0, log.stat().st_size - 65536))
        rows = stream.read().splitlines()
    markers = [line for line in rows if line in (BANK, COLD)]
    require(len(markers) == 1, 'one native stop required')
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
    nonce = state/'protocol-nonce-owner-v1'
    require(nonce.resolve(strict=True) == nonce and nonce.is_dir()
            and not os.path.lexists(state/'layout-transition.pending.json')
            and not any(p.name.endswith('.intent.json') or '.json.tmp-' in p.name
                        for p in (state/'protocol-nonce-owner-v1').iterdir()), 'recovery pending')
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
               CODED_RELEASE_CHANNEL='beta', CODED_SOURCE_COMMIT=offer['source_commit'],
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
                    and values['CODED_RELEASE_CHANNEL'] == 'beta' and values['CODED_ANT_V3_LIVE_SUBMIT'] == '1',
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
            with log.open('xb') as raw:
                native = subprocess.Popen(cmd, cwd=root, env=runtime_env, stdin=subprocess.DEVNULL,
                                          stdout=raw, stderr=subprocess.STDOUT, pass_fds=(fd,),
                                          start_new_session=True)
                observers = []
                sent_stop = False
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
                            native.terminate()
                            sent_stop = True
                        if not sent_stop and time.monotonic() >= next_poll:
                            next_poll = time.monotonic() + POLL_SECONDS
                            try:
                                fresh = reader.channel_offer(reader._status(), 'beta')
                                if fresh != offer:
                                    next_root = stage(reader, store, fresh)
                                    nonce = state/'protocol-nonce-owner-v1'
                                    if nonce.is_dir() and not any(nonce.glob('*.intent.json')):
                                        pending = (next_root, fresh)
                            except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
                                print('CODED Beta update held: ' + str(error), file=sys.stderr, flush=True)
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
            result = stopped(state, namespace, log, previous)
            if pending and not stopping:
                require(result == 'bank', 'automatic update requires a complete native bank stop')
                return pending
            return None


def require_machine_identity(path=Path('/etc/machine-id')):
    """Check the same input format as the R02 native namespace derivation."""
    try:
        machine = path.read_text().strip()
    except (OSError, UnicodeError) as error:
        raise ValueError('Linux machine ID is unreadable: check /etc/machine-id on this host') from error
    require(re.fullmatch(r'[0-9a-f]{32}', machine),
            'Linux machine ID is missing or invalid: /etc/machine-id must contain 32 lowercase hex digits. '
            'Keep the machine ID previously used by any existing miner state.')



def empty_miner_state(base):
    """Allow identity provisioning only before any default CLI state is bound."""
    if not os.path.lexists(base):
        return True
    private(base)
    for worker in base.iterdir():
        if worker.is_symlink() or not worker.is_dir():
            return False
        state = worker / 'ant-v3'
        if not os.path.lexists(state):
            continue
        if state.is_symlink() or not state.is_dir():
            return False
        for member in state.iterdir():
            info = member.lstat()
            if (member.name != '.runtime-mode.lock' or not stat.S_ISREG(info.st_mode)
                    or info.st_uid != 0 or info.st_size != 0):
                return False
        # The prior holder might have locked an empty state while enrolling.
        lock = state / '.runtime-mode.lock'
        if lock.exists():
            with singleton(lock):
                if any(member.name != lock.name for member in state.iterdir()):
                    return False
    return True



def setup_commands(label, commands):
    """Keep package-manager diagnostics available without filling the terminal."""
    print('CODED setup: ' + label + '…', flush=True)
    env = dict(os.environ, DEBIAN_FRONTEND='noninteractive')
    with tempfile.NamedTemporaryFile(prefix='coded-linux-setup-', suffix='.log', delete=False) as report:
        try:
            for command in commands:
                subprocess.run(command, check=True, env=env, stdout=report, stderr=subprocess.STDOUT)
        except (OSError, subprocess.SubprocessError) as error:
            report.flush()
            with open(report.name, 'rb') as recent:
                recent.seek(max(0, os.fstat(recent.fileno()).st_size - 12288))
                print(recent.read().decode(errors='replace'), file=sys.stderr, end='')
            raise ValueError(f'{label} failed; full log: {report.name}') from error
    print(f'CODED setup: {label} complete. Log: {report.name}', flush=True)


def provision_machine_identity(home, override, path=Path('/etc/machine-id')):
    try:
        require_machine_identity(path)
    except ValueError:
        pass
    else:
        return
    require(not override, 'cannot provision a machine ID for a custom CODED_BASE_DIR')
    require(not path.is_symlink(), 'cannot provision an indirect /etc/machine-id')
    present = path.read_text().strip() if path.exists() else ''
    require(present in ('', 'uninitialized'), 'existing invalid Linux machine ID needs operator review')
    require(empty_miner_state(home/'.coded-miner/public'), 'existing miner state requires its original machine ID')
    setup = Path('/usr/bin/systemd-machine-id-setup')
    if not setup.is_file():
        apt = Path('/usr/bin/apt-get')
        require(apt.is_file(), 'automatic machine ID setup requires Ubuntu or Debian with apt-get')
        setup_commands('installing machine-ID tools', [
            [str(apt), 'update'],
            [str(apt), 'install', '-y', '--no-install-recommends', 'systemd'],
        ])
    require(setup.is_file(), 'systemd-machine-id-setup unavailable')
    setup_commands('initializing machine ID', [[str(setup)]])
    require_machine_identity(path)

def main():
    args = parse(sys.argv[1:])
    require(sys.platform == 'linux' and os.uname().machine == 'x86_64' and os.geteuid() == 0
            and sys.flags.isolated, 'EP244 Linux Beta requires a root-owned x86-64 install')
    require(re.fullmatch(r'[A-Z]{60}', os.environ.get('WALLET', '')), 'Qubic wallet required')
    worker = os.environ.get('WORKER', '')
    require(re.fullmatch(r'[A-Za-z0-9_.-]{1,64}', worker) and worker not in ('.','..'),
            'valid worker name required')
    os.umask(0o077)
    home = Path(os.environ['HOME'])
    require(home.is_absolute(), 'absolute home required')
    override = os.environ.get('CODED_BASE_DIR')
    if args.provision:
        with singleton(private(Path('/run'))/'coded-machine-id-provision.lock'):
            provision_machine_identity(home, override)
    require_machine_identity()
    public = private(Path(override)) if override else private(private(home/'.coded-miner')/'public')
    base = private(public/worker)
    stopping = []
    for sig in STOP_SIGNALS:
        signal.signal(sig, lambda *_: stopping.append(True))
    with singleton(base/'.ep244-launch.lock'), tempfile.TemporaryDirectory(prefix='.ep244-readers-', dir=base) as tmp:
        reader = readers(Path(tmp))
        state, logs, store = (private(base/name) for name in ('ant-v3','logs','verified-beta'))
        current = reader.channel_offer(reader._status(), 'beta')
        root = stage(reader, store, current)
        while not stopping:
            print(f'CODED Linux Beta {current["source_commit"]} | {args.backend} | {worker}', flush=True)
            selected = launch(reader, root, args, current, state, logs, stopping, store)
            if selected is None:
                break
            root, current = selected


if __name__ == '__main__':
    try:
        main()
    except Exception as error:
        print('CODED Linux Beta held: ' + str(error), file=sys.stderr)
        raise SystemExit(75)
