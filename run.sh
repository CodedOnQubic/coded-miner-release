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
  mac_bootstrap_commit=883451a43f7ffeb47c09799a6b59621b865d173f
  mac_bootstrap_sha=7b8613fdc5a7fb06425d4e2da05761acdbb05e01acaa6af8e0d4098c71b4995d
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
import base64
import ctypes
import errno
import hashlib
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import zlib

API = 'https://api.codedonqubic.com/admin/release/channel-status'
LIMIT = 2 * 1024 * 1024
BOOTSTRAP = 'native2-public-bootstrap.py'
RECEIVER_PIN = 'native2-public-bootstrap.sha256'
RECEIVER_MANIFEST = 'native2-public-tools.json'
RECEIVER_STORE = 'native2-candidates'
DIR_FLAGS = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
LEGACY_RECEIVER_SHA256 = 'ea9bf30bb8d593b2350202a2fa61c273be997781d93a2a752d422e7f0235bb20'
LEGACY_MANIFEST_SHA256 = 'b674500e176c0f6c3b4f775598f2ccda4f4cb335db50f95ba54fa844eb022cc4'
# Exact external receiver bundle rendered from Source ebd0247df69581606af14272066b451b96f662fe; D9 package unchanged.
RECEIVER_MANIFEST_SHA256 = 'b674500e176c0f6c3b4f775598f2ccda4f4cb335db50f95ba54fa844eb022cc4'
RECEIVER_SHA256 = '2c1e1b17541ab353fecb73c6f19a93e0a171c737592d2cd4a632dfc453f06715'
RECEIVER_BUNDLE_SHA256 = '7597f40b243c41ce3213110df5ba2ae74a750fead47094079fbbd1bebdc9934a'
RECEIVER_BUNDLE = (
    'eNrsvQtX21iWMPpXVNX3juyKbPwAY0hpZihwKkwRoIGkqgf8acmWDO741ZZNQqfz3+9+nLckY1KZ+313rVu9OljSeZ999tnv'
    '/eXH4XyZtnab0WA9niRRvF49zJfj1VN98fTj4Y939L/e53i48nqXUMxbLNPHcfrJu17F9+nOYj2YjIe1xXjmxUm8WKXLwJvN'
    'V94ixja8+dKDmuPHeDWeQwnV9t3sbnbzkHrDeDJJl162Xiwm4zTz4skyjZMn7yHOHmqD+XqWQJHZfDaGgl4yH66n6WyV1b2j'
    '4WoNb9aLbAUVpnezbL5eDtOdwXy+glfxwhvPskU65G6hFej2fjyLJ7VjmK33D6g8HkGj9H2ZTmMYf5bCoONVioPjec/G08V8'
    'uaLRTMYD9fz3bA7jHy3nU5jnCj954svleplezrPx50t4r8ovU5zv8cVVzws9PxmlraTZbO43R4Oksdvo7nXjRrfZGoyGB/uj'
    '9m57mBx0Rq19/252eXoeXR+/7b07worDeZIm9el4Np7d1z7Nlx9rtGW4+Fn9sQXlr2+Ofu3lagwWi4NGoyFK6014bIsu3pz2'
    'zk6uocIXPxs+wGr4gedDP+nympb1eD6djlf4kpo4ki2cJvguntzj08P01xRq0JL6wd3Ms/7zEcp0O6s4+3g6XUxS3E+qcv0Q'
    't/Y69G2+mE/m909vYdXxeZxl63R5SYD2W/r0Nv1c0HycPMazYXrzsEyzh/mEBvZpPEvmn34fJytqZ5Vmq4vZ5OkyHn4E0PW/'
    '3s3OTj/0oje93gnNfTifrdLPq2tegkOxepPxYzpK4Ue6mA8faqJQ/bGJbY6W8TT9nfrxD7v7nYY7Mn+xHA/Tk3gVf0iXGS7N'
    'of+P9QCODC5Ijb7WPjZbNW4vexiPVsfxwj9sdrq5trJZvIDZlY4QV7UmC9EI3RZW8fI+XR1DtSFUH8CJWD41mrV1V/SPLVwu'
    '56v5cD7xD1tfEW7vZkk68mbQQeUxnqzTAOA5hhNQPeTWxyM68fTtUHe4jMdZ6n3At73lcr6s+HgAENFcXvU+nPZ+j355f3p2'
    'Eh29v3l7cXV687dDz38lWtbdqtPPfcs+l+lqvZx5FTyJ9WQ9XWRybBkcuOhj+pSFN0t65lM9X2ZhxQ9wjod+NQc/6r90lsER'
    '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'
)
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
    try:
        raw = subprocess.check_output(['/usr/bin/curl', '--disable', '--fail', '--silent',
            '--show-error', '--proxy', '', '--noproxy', '*', '--proto', '=https',
            '--connect-timeout', '5', '--max-time', '10', '--max-filesize', str(LIMIT),
            '--write-out', '%{http_code}', API], timeout=12, env={'PATH':'/usr/bin:/bin', 'LC_ALL':'C'})
    except (FileNotFoundError, PermissionError) as error:
        raise ValueError("System curl is missing or not executable at /usr/bin/curl. "
                         "Install your Linux distribution's curl package.") from error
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


def protected_directory(fd):
    info = os.fstat(fd)
    require(info.st_uid == 0 and not info.st_mode & 0o022, 'unprotected Linux bootstrap directory')


def read_original(directory, name, limit):
    fd = os.open(name, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW, dir_fd=directory)
    try:
        info = os.fstat(fd)
        require(stat.S_ISREG(info.st_mode) and info.st_uid == 0 and info.st_nlink == 1
                and not info.st_mode & 0o022 and 0 < info.st_size <= limit, 'unprotected Linux bootstrap original')
        with os.fdopen(os.dup(fd), 'rb') as stream:
            raw = stream.read(limit + 1)
        def stamp(item):
            return (item.st_dev, item.st_ino, item.st_mode, item.st_uid, item.st_gid, item.st_nlink,
                    item.st_size, item.st_mtime_ns, item.st_ctime_ns)
        named = os.stat(name, dir_fd=directory, follow_symlinks=False)
        require(len(raw) == info.st_size and stamp(named) == stamp(info) == stamp(os.fstat(fd)),
                'Linux bootstrap original changed')
        return fd, raw
    except BaseException:
        os.close(fd)
        raise


def original_bytes(directory, name, limit):
    fd, raw = read_original(directory, name, limit)
    os.close(fd)
    return raw


def digest(raw):
    return hashlib.sha256(raw).hexdigest()


def receiver_index(raw, expected=RECEIVER_MANIFEST_SHA256):
    require(digest(raw) == expected, 'Linux receiver tools manifest SHA mismatch')
    return json.loads(raw, object_pairs_hook=unique)['sha256']


def receiver_members(index):
    return {BOOTSTRAP, RECEIVER_PIN, RECEIVER_MANIFEST, *index}


def verify_receiver(directory, expected=RECEIVER_SHA256, manifest=RECEIVER_MANIFEST_SHA256, shared_store=True):
    protected_directory(directory)
    index = receiver_index(original_bytes(directory, RECEIVER_MANIFEST, 16384), manifest)
    require(set(os.listdir(directory)) == receiver_members(index) | ({RECEIVER_STORE} if shared_store else set()),
            'foreign Linux receiver entries')
    if shared_store:
        store = os.open(RECEIVER_STORE, DIR_FLAGS, dir_fd=directory)
        try:
            protected_directory(store)
        finally:
            os.close(store)
    for name, pin in index.items():
        require(digest(original_bytes(directory, name, LIMIT)) == pin, 'Linux receiver tool SHA mismatch')
    pin = original_bytes(directory, RECEIVER_PIN, 65)
    fd, raw = read_original(directory, BOOTSTRAP, LIMIT)
    if digest(raw) != expected or pin != expected.encode('ascii') + b'\n':
        os.close(fd)
        raise ValueError('Linux bootstrap protected SHA mismatch')
    return fd


def embedded_receiver():
    compressed = base64.b64decode(RECEIVER_BUNDLE, validate=True)
    require(digest(compressed) == RECEIVER_BUNDLE_SHA256, 'Linux receiver bundle SHA mismatch')
    inflater = zlib.decompressobj()
    body = inflater.decompress(compressed, LIMIT)
    require(inflater.eof and not inflater.unused_data, 'invalid Linux receiver bundle extent')
    members = {name: content.encode('utf-8') for name, content in
               json.loads(body, object_pairs_hook=unique).items()}
    index = receiver_index(members[RECEIVER_MANIFEST])
    require(set(members) == receiver_members(index), 'incomplete Linux receiver bundle')
    require(all(digest(members[name]) == pin for name, pin in index.items())
            and digest(members[BOOTSTRAP]) == RECEIVER_SHA256
            and members[RECEIVER_PIN] == RECEIVER_SHA256.encode('ascii') + b'\n', 'Linux receiver bundle member SHA mismatch')
    return members


def activate_receiver(parent, stage, target='coded-miner'):
    # Plain rename can replace an existing empty directory. This operation never replaces.
    require(target in ('coded-miner', 'coded-miner-receiver-' + RECEIVER_SHA256), 'Linux receiver target denied')
    rename = getattr(ctypes.CDLL(None, use_errno=True), 'renameat2', None)
    require(rename is not None, 'Linux atomic receiver activation unavailable')
    rename.argtypes = (ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint)
    rename.restype = ctypes.c_int
    rename_noreplace = 1
    if rename(parent, os.fsencode(stage), parent, os.fsencode(target), rename_noreplace) != 0:
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error))


def install_receiver(parent, sibling=False):
    require(os.geteuid() == 0, 'EP243 first receiver installation requires root')
    members = embedded_receiver()
    parent_path = f'/proc/self/fd/{parent}'
    path = tempfile.mkdtemp(prefix='.coded-miner.receiver-', dir=parent_path)
    stage = os.path.basename(path)
    committed = False
    try:
        directory = os.open(stage, DIR_FLAGS, dir_fd=parent)
        try:
            for name, raw in sorted(members.items()):
                fd = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o444, dir_fd=directory)
                with os.fdopen(fd, 'wb') as stream:
                    stream.write(raw)
                    stream.flush()
                    os.fchmod(stream.fileno(), 0o444)
                    os.fsync(stream.fileno())
            if not sibling:
                os.mkdir(RECEIVER_STORE, mode=0o700, dir_fd=directory)
            os.close(verify_receiver(directory, shared_store=not sibling))
            if sibling:
                os.fchmod(directory, 0o555)
            os.fsync(directory)
        finally:
            os.close(directory)
        try:
            target = 'coded-miner-receiver-' + RECEIVER_SHA256 if sibling else 'coded-miner'
            activate_receiver(parent, stage, target)
        except OSError as error:
            if error.errno != errno.EEXIST:
                raise
            # A concurrent installer may have completed. The caller verifies the exact winner.
            return
        committed = True
        os.fsync(parent)
    finally:
        if not committed:
            shutil.rmtree(path)


def select_receiver(parent, directory):
    # Existing A3 is a measured predecessor, never arbitrary root-owned code.
    # The canonical cache stays at its original path and inode. No old file,
    # package, lock, runtime state or running process is changed here.
    source = original_bytes(directory, BOOTSTRAP, LIMIT)
    if digest(source) == RECEIVER_SHA256:
        return verify_receiver(directory)
    require(digest(source) == LEGACY_RECEIVER_SHA256, 'unsupported Linux receiver predecessor')
    os.close(verify_receiver(directory, LEGACY_RECEIVER_SHA256, LEGACY_MANIFEST_SHA256))
    identity = lambda info: (info.st_dev, info.st_ino, info.st_uid, info.st_gid, info.st_mode)
    canonical = identity(os.fstat(directory))
    store = os.open(RECEIVER_STORE, DIR_FLAGS, dir_fd=directory)
    try:
        original_store = identity(os.fstat(store))
        name = 'coded-miner-receiver-' + RECEIVER_SHA256
        try:
            generation = os.open(name, DIR_FLAGS, dir_fd=parent)
        except FileNotFoundError:
            install_receiver(parent, sibling=True)
            generation = os.open(name, DIR_FLAGS, dir_fd=parent)
        try:
            os.close(verify_receiver(directory, LEGACY_RECEIVER_SHA256, LEGACY_MANIFEST_SHA256))
            require(identity(os.fstat(directory)) == canonical ==
                    identity(os.stat('coded-miner', dir_fd=parent, follow_symlinks=False)),
                    'Linux receiver predecessor changed')
            require(identity(os.fstat(store)) == original_store ==
                    identity(os.stat(RECEIVER_STORE, dir_fd=directory, follow_symlinks=False)),
                    'Linux receiver candidate store changed')
            return verify_receiver(generation, shared_store=False)
        finally:
            os.close(generation)
    finally:
        os.close(store)


def bootstrap_fd():
    root = os.open('/', DIR_FLAGS)
    try:
        protected_directory(root)
        parent = os.open('opt', DIR_FLAGS, dir_fd=root)
        try:
            protected_directory(parent)
            try:
                directory = os.open('coded-miner', DIR_FLAGS, dir_fd=parent)
            except FileNotFoundError:
                install_receiver(parent)
                directory = os.open('coded-miner', DIR_FLAGS, dir_fd=parent)
            try:
                return select_receiver(parent, directory)
            finally:
                os.close(directory)
        finally:
            os.close(parent)
    finally:
        os.close(root)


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
    except (OSError, ValueError, UnicodeError, KeyError, TypeError, zlib.error, subprocess.SubprocessError) as error:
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
