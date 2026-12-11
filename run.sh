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
  if [[ "$coded_mac_arg" == -qc ]]; then coded_mac_native_request=1; fi
  case "$coded_mac_arg" in --backend=mac|--backend=neon) coded_mac_native_request=1 ;; --backend) coded_mac_backend_value=1 ;; esac
done
# Apple Silicon Beta bootstraps before any host Python lookup.
if [[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 && ( "$coded_mac_native_beta" == 1 || "$coded_mac_native_request" == 1 ) ]]; then
  if [[ "${CODED_ALLOW_FEATURE_VALIDATION:-0}" == 1 && -n "${CODED_MAC_BOOTSTRAP_LOCAL:-}" ]]; then
    [[ "$CODED_MAC_BOOTSTRAP_LOCAL" = /* && -f "$CODED_MAC_BOOTSTRAP_LOCAL" ]] || exit 64
    echo 'MACOS_BOOTSTRAP_QUALIFICATION_OVERRIDE=1'
    exec /bin/bash "$CODED_MAC_BOOTSTRAP_LOCAL" "$@"
  fi
  mac_bootstrap_commit=8ce65c226d86398bea86aa2312d47140ae228a55
  mac_bootstrap_sha=dee71042f2cf243da23511c7a4548ed0c1ae8af41240466066c833e8e8286345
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
# Exact external receiver bundle rendered from Source 090a1bf157e4ed338acce04534e4c3f2edc21cd9; EP243 Farm and Farm+Ada package readers.
RECEIVER_MANIFEST_SHA256 = '19df9d53cbca1cefc79dbdac86cbe378df489aaea749b1981da041a94182fdd4'
RECEIVER_SHA256 = '03d5080b6941f0aef88fce20913e09073422b2feb13b0d9ec6dc6acadc752866'
RECEIVER_BUNDLE_SHA256 = '741b1be6eb4330dc2c69be978414dbe3bd81f7de41239759518fa438a6ef37a6'
RECEIVER_BUNDLE = (
    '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'
    '03dkUpjXhf77dHNi70W49+TWf04GMG95jOpl2juSqVBgsTc5ckj+t+vlPHE2/v+auQrNnCHKbquMc1VwuJJbaOBeZqz2QnXb'
    'Ris/R/Vm31tq5Zvnm/d6Gh/VRamrWXtWpUaAjvg6IzXVaUfG5Yjpe0I18gd49zZeTsVFiDYvT/lGTlz2eH898n6Z00XSGZEX'
    'KDaNsVW0T47hgFzRxYtuHm98WDOX/StdNr0jqZ0bTTK8xVkt1znaAtPOw6rp5ywna0zdxrvr64srNdBlgOXQuQU22Ohj7in2'
    'n0YurqpggHMQuWbZmK3n5pM0BiozOPsABRYgCATSRQf/DKFuIG6u0EwbZS6+vuLx5M+7zsDqPKmHbO4oF8XDPK/wrnGdasRP'
    'ZNf1w3oI6AAiZa5ereLlOJvo8qt0uuAX1MunNP4I3Jvs5Xd4hD34JiOEipdPohhiei4L/QYIN0mv4ZVUX4YvVl6G30NniRQs'
    '/F6KxPB7KQzD76ElZOIX+r3eKN7rot4uGbY6/aQ3Go2G+3vJfg91hHswQOh5D2C1l7R2Ry0EW7d1AIM9aKMCtkWa3fO3J6cA'
    '8THs3kYOJ9uqMVqsG8THAWN7XqoDQj+Z5BwkGlYFwUODTqGGMI7cEX/zHaDDM2Rbd3BFLk50a/Eia1LN+Yw0StQuSikzWXln'
    '9BDPZumkgVi8zhE5js8vBm+ea2ORmUPSQ8ERXF0NrsWRKkY8BKGjgVfY+aoJ26F5/y8oB0ffLydnoc+tNwR1bCha12BmvYmb'
    '00dvqd9OrsN2p/8jngM//tgB6gFH3YdBJ7ocHL0ZXOKRB90iqg0Pxmkf5KaDYWe/vTvst7ppa9ROunG81+t0Ru12CqgD2NFN'
    '98aApgfwZ2/YbrX2d3F74H3U+dursLAVTTWn1MhWKWQ3qGHp0ms7f6NKTyPH0cj1MyI3o+ddh7DP/CFmde+2il6spL2Ecjgy'
    'yEXoRc5BcWPcahxI5yBsg12DREWsQT+b8Dlb1PyWLzpOUhq7IWbScOJsmdeW80+56Z9DLfANLH16TWuGqhjuJgzxN30K/GS9'
    'mLBRwn9enZ+hAs+vv9b2JOvUOtMNSRHZ2vnwH8AsRDSM6GE+/xjSz4C0XdFoPoPdNVuFk3gKRMiLDmkgrFxA7wY4ejPRsW/6'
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
        mode = [arg for arg in args if arg not in ('--beta','-beta','--latest','-latest','-qc')]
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


def selected_offer(value, args, env):
    if '-qc' in args:
        return offer(value.get('linux_latest'), 'latest')
    return select(value, beta_requested(args, env))


def main(args):
    if args[0] == 'probe':
        resolved = selected_offer(status(), args[1:], os.environ)
        if resolved is None:
            return 42  # Only an observed Legacy channel may fall through.
        print('|'.join(resolved))
        return 0
    require(len(args) >= 3 and args[0] == 'exec' and args[2] == '--', 'Linux bootstrap handoff arguments')
    expected = args[1].split('|')
    resolved = selected_offer(status(), args[3:], os.environ)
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
for coded_arg in "$@"; do
  if [[ "$coded_arg" == -qc ]]; then
    echo 'ERROR: qualified Latest for Qubic Church is unavailable on this platform' >&2
    exit 69
  fi
done
coded_v70_base="${TMPDIR:-/tmp}/coded-public-runner-${CODED_PUBLIC_RUNNER_BASE_COMMIT}.sh"
coded_v70_tmp="${coded_v70_base}.tmp.$$"
if [ ! -s "$coded_v70_base" ]; then
  curl -fsSL --retry 3 --connect-timeout 5 --max-time 30 "${CODED_PUBLIC_RUNNER_BASE_URL}?cb=$(date +%s)" -o "$coded_v70_tmp"
  grep -Fq 'M1091V65_MAC_BETA_PRODUCTIVE_RUNTIME_BRIDGE' "$coded_v70_tmp"
  mv -f "$coded_v70_tmp" "$coded_v70_base"
fi
chmod 0755 "$coded_v70_base" 2>/dev/null || true
exec bash "$coded_v70_base" "$@"
