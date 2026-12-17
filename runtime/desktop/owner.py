"""One unprivileged Linux App session. Channel polling belongs to the App."""
import argparse
import contextlib
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import signal
import socket
import stat
import subprocess
import sys
import tempfile
import time

TOOLS = Path('/opt/coded-miner/desktop-244')
STORE = Path('/var/lib/coded-miner-desktop')
SOCKET = '/run/coded-miner-stage.sock'
POOL = 'pool.codedonqubic.com:7777'
API = 'https://api.codedonqubic.com'
COLD = b'[RUNTIME] ANT_V3_COLD_STOP ready=1 work_started=0 handoff_receipt=0'
BANK = b'[RUNTIME] ANT_V3_WORK_BANK_STOP ready=1 same_layout_only=1 flat_conversion=0'


def require(valid, reason):
    if not valid:
        raise ValueError(reason)


def parse(argv):
    p = argparse.ArgumentParser(allow_abbrev=False)
    channel = p.add_mutually_exclusive_group(required=True)
    for name in ('beta', 'latest'):
        channel.add_argument('--' + name, action='store_const', const=name, dest='channel')
    p.add_argument('--stage-only', action='store_true')
    p.add_argument('--probe-no-submit', action='store_true')
    p.add_argument('--expect-archive-sha256', dest='digest', required=True)
    p.add_argument('--threads', type=int)
    mode = p.add_mutually_exclusive_group()
    mode.add_argument('--backend', choices=['hybrid'])
    mode.add_argument('-avx2', dest='cpu', action='store_const', const='avx2')
    mode.add_argument('-avx512', dest='cpu', action='store_const', const='avx512')
    p.add_argument('-cuda', action='store_true')
    a = p.parse_args(argv)
    require(re.fullmatch('[a-f0-9]{64}', a.digest) and a.digest.strip('0'), 'archive identity')
    require(not (a.backend and a.cuda), 'conflicting GPU flags')
    a.backend = a.backend or ('hybrid' if a.cuda and a.cpu else 'cuda' if a.cuda else a.cpu or 'auto')
    if a.backend == 'cuda':
        require(a.threads is None, 'CUDA-only width comes from the manifest')
        a.threads = 512
    else:
        ceiling = min(len(os.sched_getaffinity(0)), 512 if a.backend == 'hybrid' else 1024)
        if a.threads is None:
            a.threads = max(1, len(os.sched_getaffinity(0)) - 1)
        else:
            require(1 <= a.threads <= (512 if a.backend == 'hybrid' else 1024), 'invalid CPU width')
        a.threads = min(ceiling, a.threads)
        require(a.threads > 0, 'unavailable CPU width')
    return a


def request(reader, args):
    with socket.socket(socket.AF_UNIX) as conn:
        conn.settimeout(480)
        conn.connect(SOCKET)
        conn.sendall((args.channel + ' ' + args.digest + '\n').encode())
        conn.shutdown(socket.SHUT_WR)
        with conn.makefile('rb') as reply:
            data = reply.read(4097)
        require(0 < len(data) <= 4096, 'installation held')
    receipt = reader.decode(data)
    root = STORE / (args.channel + '-' + args.digest) / 'coded-miner'
    require(receipt.get('root') == str(root), 'different generation directory')
    return root, receipt


def confirm(reader, args, root, receipt):
    offer = reader.channel_offer(reader._status(), args.channel)
    require(offer['archive_sha256'] == args.digest, 'offer changed since selection')
    expected = {key: offer[key] for key in ('channel', 'version', 'source_commit', 'archive_sha256')}
    require(receipt == dict(expected, root=str(root)), 'unexpected receipt')
    proof = reader.open_public_package(root)
    proof.verify()
    origin = reader.decode(reader.read(root.parent / reader.ORIGIN))
    require(all(origin.get(key) == value for key, value in offer.items()), 'installed origin mismatch')
    reader.audience(root, reader.decode(reader.read(root / 'release_manifest.json')))


def private(folder):
    folder.mkdir(mode=0o700, exist_ok=True)
    info = folder.lstat()
    require(folder.resolve(strict=True) == folder and stat.S_ISDIR(info.st_mode)
            and info.st_uid == os.geteuid() and not info.st_mode & 0o022, 'unprotected worker directory')
    return folder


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


def activate(root, state, args, env, fd, temp):
    from linux_v1306_runtime import verify_prepared
    ctx = argparse.Namespace(root=root, state=state, lease_fd=fd,
                             activation_out=temp/'activation', verify_prepared=temp/'prepared')
    output = verify_prepared(ctx)
    record = json.loads(ctx.verify_prepared.read_bytes())
    from linux_v1306_runtime import _env_bytes
    values = record['values']
    require(record['handoff'] is None and _env_bytes(values) == output, 'verified activation required')
    require(values['CODED_RELEASE_CHANNEL'] == args.channel and values['CODED_NATIVE_MODE_HANDOFF'] == '1'
            and values['CODED_SOURCE_COMMIT'] == env['CODED_SOURCE_COMMIT'], 'different activated offer')
    return values


def run(root, state, env, values, log, fd, stopping):
    exe = values['MINER_EXE']
    cmd = [exe, '--pool', env['POOL'], '--worker', env['WORKER'], '--wallet', env['WALLET'], '--threads', values['THREADS']]
    run_env = {**env, **values, 'CODED_RUN_LOG':str(log), 'RUN_LOG':str(log), 'CODED_MINER_BINARY':exe,
               'CODED_BACKEND':values['BACKEND'], 'CODED_THREADS':values['THREADS'],
               'CODED_RIG_ID':values['CODED_BPP9000_NONCE_NAMESPACE_SLOT']}
    run_env.update(CODED_KERNEL_BACKEND=values['BACKEND'], CODED_SELECTED_BACKEND=values['BACKEND'],
                   CODED_LOG_FILE=str(log))
    require(not stopping, 'cancelled before launch')
    stop = state/'bank-stop-v1.json'
    previous = (stop.stat().st_ino, stop.stat().st_ctime_ns) if stop.exists() else None
    with log.open('xb') as stream:
        native = subprocess.Popen(cmd, cwd=root, env=run_env, pass_fds=(fd,), stdin=subprocess.DEVNULL,
                                  stdout=stream, stderr=subprocess.STDOUT)
        observer = None
        signalled = False
        try:
            side_env = dict(run_env, CODED_ANALYTICS2_REQUIRE_PROCESS_OWNER='YES',
                            CODED_ANALYTICS2_REQUIRE_PID_ELF='YES', CODED_ANALYTICS2_REQUIRE_NATIVE_FRAME='YES',
                            CODED_RUNTIME_SIDECAR_PARENT_PID=str(os.getpid()), CODED_MINER_PID=str(native.pid),
                            CODED_RUNTIME_PROCESS_ID=str(native.pid))
            observer = subprocess.Popen(['/usr/bin/python3','-B',str(root/'coded-runtime-sidecar.py')], env=side_env,
                                        cwd=root, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            require(native.poll() is None and os.path.samefile('/proc/%s/exe' % native.pid, exe)
                    and observer.poll() is None, 'wrong child')
            live = dict(run_id=env['CODED_RUN_ID'], pid=native.pid, log_path=str(log),
                        archive_sha256=env['CODED_ARCHIVE_SHA256'], channel=env['CODED_RELEASE_CHANNEL'])
            print('LINUX_RUN_READY=' + json.dumps(live, sort_keys=True, separators=(',', ':')), flush=True)
            while native.poll() is None:
                if stopping and not signalled:
                    native.terminate()
                    signalled = True
                time.sleep(.2)
        finally:
            if native.poll() is None:
                if not signalled:
                    native.terminate()
                native.wait()
            if observer:
                if observer.poll() is None:
                    observer.terminate()
                observer.wait()
    require(signalled and native.returncode == 0, 'unconfirmed native shutdown')
    return stopped(state, run_env['CODED_RIG_ID'], log, previous)


def probe_policy(reader, args, receipt, guard=Path('/run/coded-desktop-qualification')):
    env = {}
    if args.probe_no_submit:
        reader.ancestry(guard)
        # A local test operator pre-enrolls this one user and this exact package.
        # Neither an environment flag nor an unsigned remote option grants live work.
        expected = dict(schema='coded.desktop.local-no-submit.v1', channel=args.channel,
                        archive_sha256=args.digest, uid=os.geteuid(), source_commit=receipt['source_commit'],
                        permitted='loopback-only', submit=False)
        require(reader.read(guard/'scope.json', 4096) == reader.canonical(expected), 'private probe not admitted')
        env.update(CODED_ANT_V3_LIVE_SUBMIT='0', POOL='127.0.0.1:1',
                   CODED_POOL_API_BASE='http://127.0.0.1:1', CODED_POOL_API_URL='http://127.0.0.1:1')
    elif os.path.lexists(guard):
        raise ValueError('private test host cannot run live')
    return env


def check_run_policy(settings, values):
    expected = settings.get('CODED_ANT_V3_LIVE_SUBMIT', '1')
    require(values.get('CODED_ANT_V3_LIVE_SUBMIT') == expected, 'activation mode mismatch')
    require(not set(values).intersection(('POOL', 'CODED_POOL_API_URL', 'CODED_POOL_API_BASE')),
            'activation cannot replace session endpoints')


def main(argv):
    require(sys.platform == 'linux' and os.uname().machine == 'x86_64' and os.geteuid() != 0
            and sys.flags.isolated and Path(__file__).resolve().parent == TOOLS, 'installed Linux user owner required')
    args = parse(argv)
    stopping = []
    for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(sig, lambda *ignored: stopping.append(True))
    sys.path.insert(0, str(TOOLS))
    import core244_public_package as reader
    reader.ancestry(TOOLS)
    root, receipt = request(reader, args)
    confirm(reader, args, root, receipt)
    if args.stage_only:
        if args.probe_no_submit:
            probe_policy(reader, args, receipt)
        print('LINUX_STAGE_READY=' + json.dumps(receipt, sort_keys=True, separators=(',', ':')), flush=True)
        return
    wallet, worker = os.environ['WALLET'], os.environ['WORKER']
    require(re.fullmatch('[A-Z]{60}', wallet) and re.fullmatch('[A-Za-z0-9_.-]{1,64}', worker)
            and worker not in ('.','..'), 'wallet or worker invalid')
    home = Path(os.environ['HOME'])
    require(home.is_absolute() and home.resolve(strict=True) == home and home.stat().st_uid == os.geteuid(), 'invalid home')
    os.umask(0o077)
    policy = probe_policy(reader, args, receipt)
    scope = 'probe-no-submit' if args.probe_no_submit else 'public'
    base = private(private(private(home/'.coded-miner')/scope)/worker)
    state, logs = private(base/'ant-v3'), private(base/'logs')
    run_id = 'PUBLIC_' + worker + '_linux-amd64_' + secrets.token_hex(12)
    env = dict(PATH='/usr/bin:/bin', LC_ALL='C', HOME=str(home), PYTHONDONTWRITEBYTECODE='1',
               WALLET=wallet, WORKER=worker, CODED_WORKER_NAME=worker, POOL=POOL, CODED_POOL_API_BASE=API,
               CODED_POOL_API_URL=API, CODED_PLATFORM='linux-amd64', CODED_RUN_ID=run_id,
               CODED_PUBLIC_THREADS_EXPLICIT='1', CODED_PUBLIC_CPU_REQUEST=args.cpu or 'auto',
               CODED_RELEASE_CHANNEL=args.channel, CODED_SOURCE_COMMIT=receipt['source_commit'],
               CODED_RELEASE_VERSION=receipt['version'], CODED_MINER_COMMIT=receipt['source_commit'],
               CODED_MINER_VERSION=receipt['version'])
    env.update(policy)
    env.update(CODED_ARCHIVE_SHA256=args.digest, CODED_POOL=env['POOL'],
               CODED_WORKER=worker, CODED_DEVICE_ID=worker, CODED_BACKEND_PLATFORM=env['CODED_PLATFORM'],
               CODED_ANALYTICS='YES', CODED_ANALYTICS_ENABLED='1')
    os.environ.clear()
    os.environ.update(env)
    sys.path.insert(0, str(root))
    with tempfile.TemporaryDirectory(dir=base, prefix='.activation-') as tmp:
        temp = Path(tmp)
        require(not stopping, 'cancelled before preparation')
        subprocess.run(['/usr/bin/python3', '-B', str(root/'linux_v1306_runtime.py'), '--prepare-fresh',
                        '--root', str(root), '--backend', args.backend, '--threads', str(args.threads),
                        '--state', str(state), '--activation-out', str(temp/'activation'),
                        '--prepared-out', str(temp/'prepared')], env=env, cwd=root, check=True, stdin=subprocess.DEVNULL)
        with lease(state) as fd:
            values = activate(root, state, args, env, fd, temp)
            confirm(reader, args, root, receipt)
            require(probe_policy(reader, args, receipt) == policy, 'qualification scope changed')
            check_run_policy(policy, values)
            result = run(root, state, env, values, logs/(run_id+'.log'), fd, stopping)
    print('LINUX_STOP_READY=' + result, flush=True)


if __name__ == '__main__':
    try:
        main(sys.argv[1:])
    except Exception as error:
        print('Linux owner held (' + type(error).__name__ + ')', file=sys.stderr)
        raise SystemExit(75)
