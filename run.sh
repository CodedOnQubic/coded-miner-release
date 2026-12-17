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
  mac_bootstrap_commit=7a670086caa9afe414a9d555bfc3b6b18a586c48
  mac_bootstrap_sha=4ac3761d1d2615b5c561e2bc44d722c119df17879561941ac20175732f0487a3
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

# EP244 Linux Beta uses the protected package installer before activation.
# Do not route an explicit Beta request through legacy Latest extraction.
if [[ "$(uname -s)" == Linux && "$(uname -m)" == x86_64 && "$coded_mac_native_beta" == 1 ]]; then
  if [[ ! -x /usr/bin/curl || ! -x /usr/bin/python3 ]]; then
    echo 'ERROR: Linux Beta needs /usr/bin/curl and /usr/bin/python3.' >&2
    exit 69
  fi
  coded_linux_helper="$(mktemp)"
  trap 'unlink "$coded_linux_helper"' EXIT
  /usr/bin/curl --disable --proto '=https' --fail --silent --show-error \
    --connect-timeout 5 --max-time 25 --max-filesize 65536 \
    'https://raw.githubusercontent.com/CodedOnQubic/coded-miner-release/c57b646d6ebe3d3da296073a4e122bd973b9ab53/runtime/linux-ep244-beta.py' \
    -o "$coded_linux_helper"
  exec /usr/bin/python3 -I -B -c '
import hashlib
from pathlib import Path
import sys
path = Path(sys.argv.pop(1))
raw = path.read_bytes()
path.unlink()
if hashlib.sha256(raw).hexdigest() != "fd4e458b63bd8325d30f2fe7a0a66f8acd99c658ce11baea98370087ea12c646":
    raise SystemExit("ERROR: Linux Beta bootstrap checksum mismatch")
exec(compile(raw, "linux-ep244-beta.py", "exec"), {"__name__": "__main__"})
' "$coded_linux_helper" "$@"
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
# Exact runtime-only provisioning bundle rendered from Miner a3f8d432743a14330d54cbd32cc5934b8c0e498b.
RECEIVER_MANIFEST_SHA256 = 'b674500e176c0f6c3b4f775598f2ccda4f4cb335db50f95ba54fa844eb022cc4'
RECEIVER_SHA256 = 'ea9bf30bb8d593b2350202a2fa61c273be997781d93a2a752d422e7f0235bb20'
RECEIVER_BUNDLE_SHA256 = '463a56f478b32ac27bb0e1a1fcefc4f800bbcc44f4e7831807f1a6d1df82d17f'
RECEIVER_BUNDLE = (
    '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'
    'Bc73D5H8sTZAFr/q/fX9KZR8d3qOUPn7xdVvEQV+gXYl1ImivfMjlGsDTLX4I04ckbhYJ75U/Is3b9RgdBVaj1wlfGtWy/eGsKkr'
    'iu0u7wmPGYHz27/9cnV6kq+JqAi639ypODYfYJWPz29O/lo2cgoWkx+S0SAfrXYruri8OX13+t/wSu2JHP+7o99g4H/8Eb05O/oV'
    'MziK9SfoCX766ctHLqrdFRV6+fqVwc/cWkFUC4JakFgjOR6Aii9m6a/Rm/c37wlUepdw9v1+iHPlZsXcZCNyqDino6vjt6c3vWOs'
    'e42VXotU8tN4gfedPJnVap6yc8zaxAFXUQKyivolQ6BlgXXCSFxciHWUX94vY4y1PfMUl6PwyWpO2btlLOxA5PFG40t0VYShkXht'
    'Tjbc0g3RCHaBQeo4AwXr/HF26N7NOcHhTqg9xssxG5oQi/Tai73Hlp1Byosnn+KnDO7iDKNzm2hQRApilcRy+cRBLb3jd4B/Pczi'
    'CK1K83J66UP91SpG1eSOoPRTFccoAQTnZU9AUH5mK6LllJPQyBCAPMYCn8ZnEbiREIbyBpQiKE9gqLwCfCPO8vJIq7SFDWjMQ3jW'
    'ylUJ06aujyexCb4xSYwL4Z4J4o7dFisVC2y2VHiLLe/Tqo6xriKP3VoBx2SLcopwuD5D0YaIpvbAKAFf/kwacHW4THU+hvfkKB/8'
    '7ZZq9F+Lmq9Cr2k5jlJ5cpyunSCTXXvvu1Y6HKOosGOoMJ6pYPQM2frc7axnKKZyddkLEb0Zu34tpBvbjjidiDGbuVDNsbuD594C'
    '1Q3WvT1s9QP+1Trsm41nadHcHWDgYE6+pmcxlEQ8RBV6xuZtCle5K5K5i4FgM56tbWdeuUIhTelbRyRQD+2BGIjEZ7lhUKO8RJJ5'
    'Qb99oRati7/IZ1d0OshqEfCWxonXY8HVUmk2h/AvEev2CJ9fJ45sqwQieofpLwUjGLPRV2g2RoIiTgpsljn0q0BeOrE2C1bZM2RN'
    'csoYjHDGtC5a9atdcDffHMZfvKv4kwfbdL9GN3eiEBjVz+eT4QNcQztCt+4h55OJUCXUWIp2wst5ZraGZwVDdMIBmtB+IO6jTOzr'
    'zAOSBCOWzDiqKjQERAg0OEQvqIVj7YiEtuWAInBp5T8Oj/8FDf0LG64yhQPvovpP1f/wA6/Iuk/ygaFcKJIJlyVEIKFDWEpE0eKo'
    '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'
    'PCo73WJeDLOshJ48PqoV+vh/Sx0AQQ=='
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


def receiver_index(raw):
    require(digest(raw) == RECEIVER_MANIFEST_SHA256, 'Linux receiver tools manifest SHA mismatch')
    return json.loads(raw, object_pairs_hook=unique)['sha256']


def receiver_members(index):
    return {BOOTSTRAP, RECEIVER_PIN, RECEIVER_MANIFEST, *index}


def verify_receiver(directory):
    protected_directory(directory)
    index = receiver_index(original_bytes(directory, RECEIVER_MANIFEST, 16384))
    require(set(os.listdir(directory)) == receiver_members(index) | {RECEIVER_STORE}, 'foreign Linux receiver entries')
    store = os.open(RECEIVER_STORE, DIR_FLAGS, dir_fd=directory)
    try:
        protected_directory(store)
    finally:
        os.close(store)
    for name, pin in index.items():
        require(digest(original_bytes(directory, name, LIMIT)) == pin, 'Linux receiver tool SHA mismatch')
    pin = original_bytes(directory, RECEIVER_PIN, 65)
    fd, raw = read_original(directory, BOOTSTRAP, LIMIT)
    if digest(raw) != RECEIVER_SHA256 or pin != RECEIVER_SHA256.encode('ascii') + b'\n':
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


def activate_receiver(parent, stage):
    # Plain rename can replace an existing empty directory. This operation never replaces.
    rename = getattr(ctypes.CDLL(None, use_errno=True), 'renameat2', None)
    require(rename is not None, 'Linux atomic receiver activation unavailable')
    rename.argtypes = (ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint)
    rename.restype = ctypes.c_int
    rename_noreplace = 1
    if rename(parent, os.fsencode(stage), parent, b'coded-miner', rename_noreplace) != 0:
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error))


def install_receiver(parent):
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
            os.mkdir(RECEIVER_STORE, mode=0o700, dir_fd=directory)
            os.close(verify_receiver(directory))
            os.fsync(directory)
        finally:
            os.close(directory)
        try:
            activate_receiver(parent, stage)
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
                return verify_receiver(directory)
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
