#!/usr/bin/env bash
# M1091V70_RUNTIME_POLICY_AUTHORITY_V1
#
# Cross-platform public Unix entrypoint for Linux and macOS.
# Desired startup policy is resolved before the proven V5 runner snapshots
# backend intent. Execution truth remains owned by Hardware Tune / the final
# productive binary and Analytics2; this wrapper never writes execution labels.

set -Eeuo pipefail

# coded.public.onboarding.v1: explicit CUDA, exclusive CPU selection, no
# argument-order-dependent mode. Validate before downloads or policy lookups.
coded_cpu_request=""
coded_auto_request=0
coded_cuda_request=0
for coded_arg in "$@"; do
  case "$coded_arg" in
    -gpu|--gpu|-gpu_only|--gpu-only)
      echo 'ERROR: use -cuda for GPU only, or -avx2/-avx512 together with -cuda for Hybrid.' >&2; exit 64 ;;
    -avx2|--avx2|-avx512|--avx512)
      coded_cpu="${coded_arg#-}"; coded_cpu="${coded_cpu#-}"
      [[ -z "$coded_cpu_request" || "$coded_cpu_request" == "$coded_cpu" ]] || { echo 'ERROR: choose one CPU backend' >&2; exit 64; }
      coded_cpu_request="$coded_cpu" ;;
    -auto|--auto) coded_auto_request=1 ;;
    -cuda|--cuda) coded_cuda_request=1 ;;
  esac
done
if [[ "$coded_auto_request" == 1 && ( -n "$coded_cpu_request" || "$coded_cuda_request" == 1 ) ]]; then
  echo 'ERROR: Auto is exclusive; select a CPU backend explicitly for Hybrid.' >&2; exit 64
fi

# Stage the new profile on explicit Beta only. Public Latest retains its
# established launcher until the same qualified SHA is manually promoted.
coded_mac_native_beta=0
coded_mac_native_request=0
coded_mac_backend_value=0
case "${CODED_BETA_REQUESTED:-${CODED_BETA:-${BETA:-}}}" in 1|yes|true|beta) coded_mac_native_beta=1 ;; esac
for coded_mac_arg in "$@"; do
  if [[ "$coded_mac_backend_value" == 1 ]]; then
    case "$coded_mac_arg" in mac|neon) coded_mac_native_request=1 ;; esac
    coded_mac_backend_value=0
  fi
  case "$coded_mac_arg" in -beta|--beta) coded_mac_native_beta=1 ;; -latest|--latest) coded_mac_native_beta=0 ;; esac
  case "$coded_mac_arg" in --backend=mac|--backend=neon) coded_mac_native_request=1 ;; --backend) coded_mac_backend_value=1 ;; esac
done
# Apple Silicon Beta bootstraps before any host Python lookup.
if [[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 && ( "$coded_mac_native_beta" == 1 || "$coded_mac_native_request" == 1 ) ]]; then
  if [[ "${CODED_ALLOW_FEATURE_VALIDATION:-0}" == 1 && -n "${CODED_MAC_BOOTSTRAP_LOCAL:-}" ]]; then
    [[ "$CODED_MAC_BOOTSTRAP_LOCAL" = /* && -f "$CODED_MAC_BOOTSTRAP_LOCAL" ]] || exit 64
    echo 'MACOS_BOOTSTRAP_QUALIFICATION_OVERRIDE=1'
    exec /bin/bash "$CODED_MAC_BOOTSTRAP_LOCAL" "$@"
  fi
  mac_bootstrap_commit=69190df45317f486e697c26f94be9610418a8942
  mac_bootstrap_sha=1f5dd15dfe5d982b22064eebebb922891892366c218046ee3d2ba89864480b19
  mac_bootstrap_dir="$HOME/.coded-miner/bootstrap"
  umask 077
  mkdir -p "$mac_bootstrap_dir"
  mac_bootstrap="$mac_bootstrap_dir/run-macos-$mac_bootstrap_commit.sh"
  if [[ ! -f "$mac_bootstrap" ]]; then
    mac_bootstrap_tmp="$(mktemp "$mac_bootstrap_dir/.download.XXXXXX")"
    /usr/bin/curl -fsSL --connect-timeout 5 --max-time 30 \
      "https://raw.githubusercontent.com/CodedOnQubic/coded-miner-release/$mac_bootstrap_commit/run-macos.sh" \
      -o "$mac_bootstrap_tmp"
    [[ "$(/usr/bin/shasum -a 256 "$mac_bootstrap_tmp" | /usr/bin/awk '{print $1}')" == "$mac_bootstrap_sha" ]] || {
      echo 'ERROR: Mac bootstrap checksum mismatch' >&2; exit 69;
    }
    /bin/mv "$mac_bootstrap_tmp" "$mac_bootstrap"
  fi
  [[ "$(/usr/bin/shasum -a 256 "$mac_bootstrap" | /usr/bin/awk '{print $1}')" == "$mac_bootstrap_sha" ]] || {
    echo 'ERROR: cached Mac bootstrap checksum mismatch' >&2; exit 69;
  }
  exec /bin/bash "$mac_bootstrap" "$@"
fi

CODED_PUBLIC_RUNNER_BASE_COMMIT="5e898b60779ea163b07bb44dd7a3e1186b414f8b"
CODED_PUBLIC_RUNNER_BASE_URL="https://raw.githubusercontent.com/CodedOnQubic/coded-miner-release/${CODED_PUBLIC_RUNNER_BASE_COMMIT}/run.sh"
CODED_RUNTIME_POLICY_SCHEMA="coded.runtime.policy.v1"
export CODED_RUNTIME_POLICY_SCHEMA

coded_v70_identity_from_config() {
  python3 - <<'PY' 2>/dev/null || true
import json, os, re
raws = [
    os.environ.get("CUSTOM_CONFIG", ""),
    os.environ.get("CUSTOM_USER_CONFIG", ""),
    os.environ.get("HIVE_CUSTOM_CONFIG", ""),
    os.environ.get("USER_CONFIG", ""),
    os.environ.get("MINER_CUSTOM_CONFIG", ""),
    os.environ.get("CODED_USER_CONFIG", ""),
    os.environ.get("EXTRA_CONFIG", ""),
]
worker_keys = ("worker", "worker_name", "WORKER", "WORKER_NAME", "CODED_WORKER", "CODED_WORKER_NAME")
rig_keys = ("rig_id", "RIG_ID", "CODED_RIG_ID")
worker = ""
rig = ""
for raw in raws:
    raw = (raw or "").strip()
    if not raw:
        continue
    obj = None
    try:
        obj = json.loads(raw)
    except Exception:
        obj = None
    if isinstance(obj, dict):
        for key in rig_keys:
            value = obj.get(key)
            if value not in (None, ""):
                rig = str(value).strip()
                break
        for key in worker_keys:
            value = obj.get(key)
            if value not in (None, ""):
                worker = str(value).strip()
                break
    if not rig:
        m = re.search(r"""(?i)["']?(?:coded_)?rig_id["']?\s*[:=]\s*["']?([A-Za-z0-9_.:-]{1,128})""", raw)
        if m:
            rig = m.group(1)
    if not worker:
        m = re.search(r"""(?i)["']?(?:coded_)?worker(?:_name)?["']?\s*[:=]\s*["']?([A-Za-z0-9_.:-]{1,128})""", raw)
        if m:
            worker = m.group(1)
    if rig or worker:
        break
print(rig)
print(worker)
PY
}

coded_v70_parse_policy() {
  POLICY_JSON="$1" python3 - <<'PY' 2>/dev/null || true
import json, os
try:
    data = json.loads(os.environ.get("POLICY_JSON") or "{}")
except Exception:
    raise SystemExit(0)
if data.get("ok") is not True or data.get("schema") != "coded.runtime.policy.v1":
    raise SystemExit(0)
managed = bool(data.get("managed"))
valid = bool(data.get("valid"))
policy = data.get("policy") if isinstance(data.get("policy"), dict) else {}
matched = data.get("matched") if isinstance(data.get("matched"), dict) else {}
backend = str(policy.get("backend") or "").strip().lower()
canonical_rig = str(matched.get("rig_id") or "").strip()
canonical_worker = str(matched.get("worker_name") or "").strip()
profile = str(policy.get("profile_version") or "").strip()
print("1" if managed else "0")
print("1" if valid else "0")
print(backend)
print(canonical_rig)
print(canonical_worker)
print(profile)
PY
}

coded_v70_policy_apply() {
  local rig worker config_identity config_rig config_worker pool query url live_json parse
  local managed valid backend canonical_rig canonical_worker profile source cache_root cache_key cache_file
  local -a filtered

  rig="${CODED_RIG_ID:-${RIG_ID:-${HIVE_RIG_ID:-}}}"
  worker="${WORKER:-${QUBIC_WORKER:-${CODED_WORKER:-${CODED_WORKER_NAME:-${WORKER_NAME:-${RIG_NAME:-}}}}}}"

  if { [ -z "$rig" ] || [ -z "$worker" ]; } && command -v python3 >/dev/null 2>&1; then
    config_identity="$(coded_v70_identity_from_config)"
    config_rig="$(printf '%s\n' "$config_identity" | sed -n '1p')"
    config_worker="$(printf '%s\n' "$config_identity" | sed -n '2p')"
    [ -n "$rig" ] || rig="$config_rig"
    [ -n "$worker" ] || worker="$config_worker"
  fi

  [ -n "$rig" ] || rig="$worker"
  [ -n "$worker" ] || worker="$rig"
  [ -n "$rig" ] || return 0

  cache_root="${CODED_RUNTIME_POLICY_CACHE_DIR:-${HOME:-/tmp}/.coded-miner/runtime-policy}"
  cache_key="$(printf '%s' "${rig:-$worker}" | tr -cd 'A-Za-z0-9_.-' | cut -c1-96)"
  [ -n "$cache_key" ] || cache_key="coded-worker"
  cache_file="$cache_root/${cache_key}.json"
  umask 077
  mkdir -p "$cache_root" 2>/dev/null || true

  pool="${CODED_POOL_API_URL:-${POOL_API_URL:-${CODED_POOL_API_BASE:-https://api.codedonqubic.com}}}"
  pool="${pool%/}"
  case "$pool" in */analytics) pool="${pool%/analytics}" ;; esac
  url="${CODED_RUNTIME_POLICY_URL:-${pool}/analytics2/runtime-policy}"

  query="$(python3 - "$rig" "$worker" <<'PYQ' 2>/dev/null || true
import sys
from urllib.parse import urlencode
rig = (sys.argv[1] or "").strip()
worker = (sys.argv[2] or "").strip()
params = {}
if rig: params["rig_id"] = rig
if worker: params["worker_name"] = worker
print(urlencode(params))
PYQ
)"

  live_json=""
  if [ -n "$query" ]; then
    live_json="$(curl -fsSL --retry 2 --connect-timeout 4 --max-time 10 "${url}?${query}" 2>/dev/null || true)"
  fi

  source="live"
  parse=""
  if [ -n "$live_json" ]; then
    parse="$(coded_v70_parse_policy "$live_json")"
    if [ -n "$parse" ]; then
      managed="$(printf '%s\n' "$parse" | sed -n '1p')"
      if [ "$managed" = "1" ]; then
        printf '%s\n' "$live_json" > "$cache_file" 2>/dev/null || true
      else
        rm -f "$cache_file" 2>/dev/null || true
      fi
    fi
  fi

  if [ -z "$parse" ] && [ -s "$cache_file" ]; then
    source="cache"
    live_json="$(cat "$cache_file" 2>/dev/null || true)"
    parse="$(coded_v70_parse_policy "$live_json")"
  fi

  [ -n "$parse" ] || return 0

  managed="$(printf '%s\n' "$parse" | sed -n '1p')"
  valid="$(printf '%s\n' "$parse" | sed -n '2p')"
  backend="$(printf '%s\n' "$parse" | sed -n '3p')"
  canonical_rig="$(printf '%s\n' "$parse" | sed -n '4p')"
  canonical_worker="$(printf '%s\n' "$parse" | sed -n '5p')"
  profile="$(printf '%s\n' "$parse" | sed -n '6p')"

  [ "$managed" = "1" ] || return 0
  if [ "$valid" != "1" ]; then
    echo "ERROR: managed CODED runtime policy is inconsistent; refusing AUTO/backend fallback" >&2
    echo "Policy identity: rig=${canonical_rig:-$rig} worker=${canonical_worker:-$worker} profile=${profile:-unknown}" >&2
    exit 78
  fi

  case "$backend" in
    auto|scalar|avx2|avx512|neon|metal|cuda|hybrid) ;;
    *)
      echo "ERROR: managed CODED runtime policy returned unsupported backend '$backend'" >&2
      exit 78
      ;;
  esac

  export CODED_RUNTIME_POLICY_MANAGED="1"
  export CODED_RUNTIME_POLICY_VALID="1"
  export CODED_RUNTIME_POLICY_SOURCE="$source"
  export CODED_RUNTIME_POLICY_AUTHORITY="miner_default_profiles"
  export CODED_RUNTIME_POLICY_BACKEND="$backend"
  export CODED_RUNTIME_POLICY_PROFILE="$profile"
  [ -n "$canonical_rig" ] && export CODED_RUNTIME_POLICY_RIG_ID="$canonical_rig"
  [ -n "$canonical_worker" ] && export CODED_RUNTIME_POLICY_WORKER_NAME="$canonical_worker"

  # Request authority: these are inputs. CODED_KERNEL_BACKEND and
  # CODED_SELECTED_BACKEND remain execution outputs and are deliberately not set.
  export CODED_HARDWARE_TUNE_REQUESTED_BACKEND="$backend"
  export CODED_PUBLIC_BACKEND_REQUEST_SNAPSHOT="$backend"
  export BACKEND="$backend"

  # A managed policy must not be undone by legacy shorthand/--backend flags
  # later in the pinned runner's argument parser. Non-backend arguments remain
  # byte-for-byte in order.
  filtered=()
  for arg in "$@"; do
    case "$arg" in
      -auto|-scalar|-avx2|-avx512|-neon|-metal|-cuda|-hybrid|-gpu|--gpu|-gpu_only|--gpu-only|--backend=*|-backend=*) ;;
      *) filtered+=("$arg") ;;
    esac
  done

  CODED_V70_FILTERED_ARGS_FILE="${TMPDIR:-/tmp}/coded-v70-args-${UID:-0}-$$"
  export CODED_V70_FILTERED_ARGS_FILE
  : > "$CODED_V70_FILTERED_ARGS_FILE"
  for arg in "${filtered[@]}"; do printf '%s\0' "$arg" >> "$CODED_V70_FILTERED_ARGS_FILE"; done
}

coded_v70_policy_apply "$@"

# Rebuild argv only when a managed policy filtered backend selectors.
if [ "${CODED_RUNTIME_POLICY_MANAGED:-0}" = "1" ] && [ -f "${CODED_V70_FILTERED_ARGS_FILE:-}" ]; then
  coded_v70_args=()
  while IFS= read -r -d '' coded_v70_arg; do coded_v70_args+=("$coded_v70_arg"); done < "$CODED_V70_FILTERED_ARGS_FILE"
  rm -f "$CODED_V70_FILTERED_ARGS_FILE" 2>/dev/null || true
  set -- "${coded_v70_args[@]}"
fi

# Route an official EP243 offer before the legacy runner's stop or extraction.
# Only the protected bootstrap may read the archive, install it, or start a miner.
if [[ "$(/usr/bin/uname -s)" == Linux ]]; then
  coded_linux_dispatch="$(/bin/cat <<'PY_CODED_LINUX_NATIVE2'
import hashlib
import json
import os
import re
import stat
import subprocess
import sys

API = 'https://api.codedonqubic.com/admin/release/channel-status'
LIMIT = 2 * 1024 * 1024
BOOTSTRAP = 'native2-public-bootstrap.py'
ASSET = 'coded-miner-beta-latest.tar.gz'
PROFILE = 'anthill-v1306-unified-beta'
READY = {'completed', 'complete', 'ok', 'ready', 'published', 'active'}
CHANNEL_STATUS_MARKER = 'M1091V50O_FINAL_CHANNEL_STATUS_AFTER_PROMOTION'
LEGACY_STATUS_MARKER = 'M1091V49B_BETA_DEV_FLOW_API'


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def unique(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, 'duplicate release channel field')
        result[key] = value
    return result


def status():
    raw = subprocess.check_output(['/usr/bin/curl', '--disable', '--fail', '--silent',
        '--show-error', '--proxy', '', '--noproxy', '*', '--proto', '=https',
        '--connect-timeout', '5', '--max-time', '10', '--max-filesize', str(LIMIT),
        '--write-out', '%{http_code}', API], timeout=12, env={'PATH':'/usr/bin:/bin', 'LC_ALL':'C'})
    require(len(raw) <= LIMIT + 3 and raw[-3:] == b'200', 'release channel HTTP status')
    value = json.loads(raw[:-3], object_pairs_hook=unique)
    require(type(value) is dict and type(value.get('public_latest')) is dict and 'beta' in value,
            'invalid release channel response')
    marker = value.get('marker')
    if marker == CHANNEL_STATUS_MARKER:
        require('linux_latest' in value and value.get('ok', True) is True,
                'invalid release channel response')
    else:
        require(marker == LEGACY_STATUS_MARKER and value.get('ok') is True,
                'invalid release channel response')
    return value


def beta_requested(args, env):
    explicit = env.get('CODED_BETA_REQUESTED') or env.get('CODED_BETA') or env.get('BETA') or ''
    beta = explicit.lower() in {'1','yes','true','beta'}
    for arg in args:
        if arg in ('--beta','-beta'):
            beta = True
        elif arg in ('--latest','-latest'):
            beta = False
    return beta


def offer(record, channel):
    require(type(record) is dict and type(record.get('core_profile')) is int and record['core_profile'] == 243
            and record.get('channel') == channel and record.get('release_profile') == PROFILE,
            'wrong EP243 Linux channel or release profile')
    commit, version = record.get('commit'), record.get('version')
    require(type(commit) is str and re.fullmatch('[a-f0-9]{40}', commit) and commit.strip('0')
            and type(version) is str and re.fullmatch('[A-Za-z0-9][A-Za-z0-9_.+-]{0,199}', version)
            and commit in version and 'beta' in version, 'EP243 release source and original tag required')
    assets = record.get('assets')
    linux = assets.get('linux') if type(assets) is dict else None
    require(type(linux) is dict and linux.get('ok') is True and linux.get('status') == 'published'
            and linux.get('commit') == commit and linux.get('version') == version and linux.get('name') == ASSET,
            'complete published EP243 Linux asset required')
    digest, size = linux.get('sha256'), linux.get('size')
    require(type(digest) is str and re.fullmatch('[a-f0-9]{64}', digest) and digest.strip('0')
            and type(size) is int and 0 < size <= 128 * 1024 * 1024, 'EP243 Linux archive integrity pin required')
    return channel, version, commit, digest, str(size)


def select(value, want_beta):
    beta = value.get('beta')
    require(not want_beta or beta is None or type(beta) is dict, 'invalid Beta channel offer')
    if want_beta and type(beta) is dict:
        disabled = value.get('beta_disabled') or {}
        require(type(disabled) is dict, 'invalid Beta disable state')
        if not (disabled.get('disabled') is True and disabled.get('commit') in (None, '', beta.get('commit'))):
            if str(beta.get('core_profile')) == '243':
                return offer(beta, 'beta')
            commit = beta.get('commit') or beta.get('source_commit')
            assets = beta.get('assets') or {}
            if (type(commit) is str and re.fullmatch('[a-f0-9]{40}', commit.lower()) and beta.get('version')
                    and all(not beta.get(key) or str(beta[key]).strip().lower() in READY for key in ('status','stage'))
                    and type(assets) is dict and all(assets.get(key) is not False and not (
                        type(assets.get(key)) is dict and (assets[key].get('ok') is False
                        or str(assets[key].get('status')).lower() in {'failed','error','missing'})) for key in ('linux','hive'))):
                return None  # The existing requested Legacy Beta is still selected.
    latest = value.get('linux_latest')
    if latest is not None:
        return offer(latest, 'latest')
    require(type(value.get('public_latest')) is dict
            and str(value['public_latest'].get('core_profile')) != '243', 'no qualified Linux Latest route')
    return None


def bootstrap_fd():
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    directory = os.open('/', flags)
    try:
        for component in ('opt','coded-miner'):
            current = os.fstat(directory)
            require(current.st_uid == 0 and not current.st_mode & 0o022, 'unprotected Linux bootstrap ancestry')
            child = os.open(component, flags, dir_fd=directory)
            os.close(directory)
            directory = child
        current = os.fstat(directory)
        require(current.st_uid == 0 and not current.st_mode & 0o022, 'unprotected Linux bootstrap directory')

        def open_original(name, limit):
            fd = os.open(name, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW, dir_fd=directory)
            try:
                info = os.fstat(fd)
                def stamp(item):
                    return (item.st_dev,item.st_ino,item.st_mode,item.st_uid,item.st_gid,item.st_nlink,
                            item.st_size,item.st_mtime_ns,item.st_ctime_ns)
                require(stat.S_ISREG(info.st_mode) and info.st_uid == 0 and info.st_nlink == 1
                        and not info.st_mode & 0o022 and 0 < info.st_size <= limit, 'unprotected Linux bootstrap original')
                with os.fdopen(os.dup(fd), 'rb') as stream:
                    raw = stream.read(limit + 1)
                named = os.stat(name, dir_fd=directory, follow_symlinks=False)
                require(len(raw) == info.st_size and stamp(named) == stamp(info) == stamp(os.fstat(fd)),
                        'Linux bootstrap original changed')
                return fd, raw
            except BaseException:
                os.close(fd)
                raise

        pin_fd, pin = open_original('native2-public-bootstrap.sha256', 65)
        os.close(pin_fd)
        fd, raw = open_original(BOOTSTRAP, LIMIT)
        if pin != hashlib.sha256(raw).hexdigest().encode('ascii') + b'\n':
            os.close(fd)
            raise ValueError('Linux bootstrap protected SHA mismatch')
        return fd
    finally:
        os.close(directory)


def headless_bindings(env, args=()):
    base = env.get('CODED_BASE_DIR')
    ticket = env.get('CODED_PARTNER_ADMISSION_FILE')
    require('CODED_HEADLESS_RESOURCE_PROFILE' not in env, 'grouped Headless GPU handoff is not supported')
    gpu_keys = ('CODED_HEADLESS_GPU_UUID','CODED_HEADLESS_EXPECTED_NAMESPACE','CUDA_VISIBLE_DEVICES','CUDA_DEVICE_ORDER')
    gpu = {key:env[key] for key in gpu_keys if key in env}
    if base is not None and '-cuda' in args:
        require(gpu, 'complete Direct Headless GPU bindings required')
    if gpu:
        require(set(gpu) == set(gpu_keys) and base is not None and ticket is None,
                'complete Direct Headless GPU bindings required')
        # The existing Direct V1 sender emits -cuda with optional channel flags.
        # The receiver proves the namespace and already-held owner descriptors.
        mode = [arg for arg in args if arg not in ('--beta','-beta','--latest','-latest')]
        require(mode == ['-cuda'], 'explicit Direct Headless CUDA mode required')
        uuid = gpu['CODED_HEADLESS_GPU_UUID']
        namespace = gpu['CODED_HEADLESS_EXPECTED_NAMESPACE']
        require(re.fullmatch(r'GPU-[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}', uuid)
                and gpu['CUDA_VISIBLE_DEVICES'] == uuid and gpu['CUDA_DEVICE_ORDER'] == 'PCI_BUS_ID',
                'exact Direct Headless GPU visibility required')
        require(re.fullmatch(r'[1-9][0-9]{9}', namespace) and 2147483648 <= int(namespace) <= 4294967295,
                'invalid Direct Headless GPU namespace')
    if base is None and ticket is None:
        return {}
    require(base and base.startswith('/') and not base.startswith('//')
            and os.path.normpath(base) == base and base.endswith('/runtime')
            and not any(ord(character) < 32 or ord(character) == 127 for character in base),
            'canonical private Headless runtime role required')
    state = os.path.dirname(base)
    require(state != '/', 'private Headless state required')
    if ticket is not None:
        require(ticket == state + '/partner-admission', 'Headless admission must share the runtime state')
        pool = env.get('POOL') or ''
        match = re.fullmatch(r'127\.0\.0\.1:([1-9][0-9]{0,4})', pool)
        require(match and int(match.group(1)) <= 65535 and env.get('CODED_POOL') == pool,
                'Headless admission requires the matching loopback transport')

    uid = os.geteuid()
    dirs = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    directory = os.open('/', dirs)
    try:
        for component in state.split('/')[1:]:
            parent = os.fstat(directory)
            require(parent.st_uid in (0,uid) and (not parent.st_mode & 0o022
                    or (parent.st_uid == 0 and parent.st_mode & stat.S_ISVTX)), 'unprotected Headless state ancestry')
            child = os.open(component, dirs, dir_fd=directory)
            os.close(directory)
            directory = child

        def verify_named(info, named):
            require((info.st_dev,info.st_ino,info.st_mode,info.st_uid,info.st_nlink)
                    == (named.st_dev,named.st_ino,named.st_mode,named.st_uid,named.st_nlink),
                    'Headless state role changed during verification')

        owner = os.fstat(directory)
        require(owner.st_uid == uid and not owner.st_mode & 0o077, 'Headless state directory must be private')
        try:
            runtime = os.open('runtime', dirs, dir_fd=directory)
        except FileNotFoundError:
            runtime = None  # The Receiver owns first creation, never the dispatcher.
        if runtime is not None:
            try:
                info = os.fstat(runtime)
                require(info.st_uid == uid and not info.st_mode & 0o077, 'Headless runtime directory must be private')
                verify_named(info, os.stat('runtime', dir_fd=directory, follow_symlinks=False))
            finally:
                os.close(runtime)
        if ticket is not None:
            fd = os.open('partner-admission', os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
            try:
                info = os.fstat(fd)
                require(stat.S_ISREG(info.st_mode) and info.st_uid == uid and info.st_nlink == 1
                        and not info.st_mode & 0o077 and 3 <= info.st_size <= 4097,
                        'private regular Headless admission required')
                named = os.stat('partner-admission', dir_fd=directory, follow_symlinks=False)
                verify_named(info, named)
                require(named.st_size == info.st_size, 'Headless admission changed during verification')
            finally:
                os.close(fd)
        verify_named(owner, os.stat(state, follow_symlinks=False))
    except OSError:
        raise ValueError('Headless state or admission role unavailable') from None
    finally:
        os.close(directory)
    bindings = {'CODED_BASE_DIR':base, **gpu}
    if ticket is not None:
        bindings['CODED_PARTNER_ADMISSION_FILE'] = ticket
    return bindings


def main(args):
    if args[0] == 'probe':
        resolved = select(status(), beta_requested(args[1:], os.environ))
        if resolved is None:
            return 42  # Only an observed Legacy channel may fall through.
        print('|'.join(resolved))
        return 0
    require(len(args) >= 3 and args[0] == 'exec' and args[2] == '--', 'Linux bootstrap handoff arguments')
    expected = args[1].split('|')
    resolved = select(status(), beta_requested(args[3:], os.environ))
    require(resolved is not None and list(resolved) == expected, 'EP243 offer changed before handoff')
    require(os.uname().machine == 'x86_64', 'EP243 Linux x86_64 required')
    headless = headless_bindings(os.environ,args[3:])
    fd = bootstrap_fd()
    os.set_inheritable(fd, True)
    keys = ('HOME','USER','LOGNAME','LANG','LC_ALL','TERM','COLORTERM','WALLET','WORKER','BACKEND','THREADS','POOL',
            'QUBIC_WALLET','QUBIC_WORKER',
            'CODED_WALLET','CODED_WORKER','CODED_WORKER_NAME','CODED_THREADS','CODED_BACKEND','CODED_POOL',
            'CODED_HARDWARE_TUNE_REQUESTED_BACKEND','CODED_RUNTIME_POLICY_BACKEND','CODED_BETA_REQUESTED','CODED_BETA','BETA')
    env = {key:os.environ[key] for key in keys if key in os.environ}
    env.update(headless)
    env['PATH'] = '/usr/bin:/bin'
    os.execve('/usr/bin/python3', ['/usr/bin/python3','-I','-B',f'/proc/self/fd/{fd}',
        '--public-linux-native2',*resolved,'--',*args[3:]], env)


if __name__ == '__main__':
    try:
        sys.exit(main(sys.argv[1:]))
    except (OSError, ValueError, UnicodeError, subprocess.SubprocessError) as error:
        print(f'ERROR: EP243 Linux bootstrap: {error}', file=sys.stderr)
        sys.exit(69)
PY_CODED_LINUX_NATIVE2
)"
  if coded_linux_offer="$(/usr/bin/python3 -I -B -c "$coded_linux_dispatch" probe "$@")"; then
    exec /usr/bin/python3 -I -B -c "$coded_linux_dispatch" exec "$coded_linux_offer" -- "$@"
  else
    coded_linux_status=$?
    [[ "$coded_linux_status" == 42 ]] || exit "$coded_linux_status"
  fi
  unset coded_linux_dispatch coded_linux_offer coded_linux_status
fi

# Delegate to the last proven public runner. Its own channel-aware updater still
# returns to main/run.sh, so every real lifecycle restart resolves policy again.
coded_v70_base="${TMPDIR:-/tmp}/coded-public-runner-${CODED_PUBLIC_RUNNER_BASE_COMMIT}.sh"
coded_v70_tmp="${coded_v70_base}.tmp.$$"
if [ ! -s "$coded_v70_base" ]; then
  curl -fsSL --retry 3 --connect-timeout 5 --max-time 30 "${CODED_PUBLIC_RUNNER_BASE_URL}?cb=$(date +%s)" -o "$coded_v70_tmp"
  grep -Fq 'M1091V65_MAC_BETA_PRODUCTIVE_RUNTIME_BRIDGE' "$coded_v70_tmp"
  mv -f "$coded_v70_tmp" "$coded_v70_base"
fi
chmod 0755 "$coded_v70_base" 2>/dev/null || true
exec bash "$coded_v70_base" "$@"
