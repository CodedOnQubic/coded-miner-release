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
# Exact external receiver bundle rendered from Source 7d7739ec4f03eaff4c90be8f39803db93adca70f; EP243 Farm and Farm+Ada package readers.
RECEIVER_MANIFEST_SHA256 = '97141388599f30cbe926065826d0772fa6de8788c8b58ba06d43596d47664dc4'
RECEIVER_SHA256 = '407f531d99adab52dbdad36fff0fe978692fed7a0d083afa1173c8c8d3b3676f'
RECEIVER_BUNDLE_SHA256 = '26364f44a2feb6e92e0069516331aa6a2c0823c6331a537179d9701eea2699b2'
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
    'uCDXhaYVMMb5Sunj4XdIfjf01mCw8LnE0YdeL1kSqsGk8RlllhWwoSZrIc9m/G76Q+ExSLIPVfyRmkNGfLayoJ3NxvMQyzYn'
    'SEtqdcdRCl82r4CnfHNyWcPCsLYRsvE8SvlmnSVh2FK+TGbB/9matzqdEh/H+YqZ+hKGqZEh7NHuRMDSYc5wNhrgaDdTwzkE'
    'U1a1horayKniVwY//hI4RdM2QExN2CAeKfji2a/gm4TzvAk844y7hYfz6PIN8pf/pt9n52/PT0/Pf5dPZz+fnh//yk/Hp+eD'
    'vw2OpZHn8slYDTaewcbHtBrjxFgPeDNdSGzMD2s5QjhJHwP6kc3m/AOWgn/cyx+4CvxrNslmH/kn7l7xGVVxEYiT9DQST5WI'
    'cDn4pcbjtFFBvzOQQb+krsOwXeH9ZrfIOMM+eT+F+hsO+qdQrHKAhqhoU0VWfZ9ATFsB7+osm6s64ru2T+HQN5Qxnx7QtITI'
    'ClAot8NDe8joYYcrRFg3TlDGrAlsC+yKr9oN2Wbd8foTJw62dTiElj7an6HKqxA/OosgmwudIUrl4nQhlgZK8KOJSuqlud/r'
    'Un+hQEU6a0Mdau47qR4jsWPydAjNY+mUMVVuyHGK58V6OQkmGUjEchP+2UP3/feXp148mc9SqcUkOeXQg+JwgO2M4C+eDvF6'
    'ssrRxDRfT5XP/8Vy/vlp5/hItpfOHrPlfIaSddN7m31OUYeYjtg4NiAThhH9yWYg3WRIbYwqKI8s0yQDcUfa6zMjF+Ftxiq0'
    'Tj94SPNRDMcksn71V0v/5qjxX3HjX3AiRs1Xjbsv7aDTan3dQQZBFiWmqh7AlBy/WbWi8CkMgfvDscBvWFB04PwEw6gxS1fH'
    'L+awAr9SfPNMq1WtyOVFMCX01k/07qeQ2LNAudmSIJwYDaLjhGEojeNSklDzOkW5Bjist/CEx1buzderxXpl3munOSxkqAWs'
    '5nI9q934O+t8uTMEjhbXGzifRiPJclw1+j2OM36ZQ8t0/wc/H+afGikyZa6iDj4uEDGgGJWczeXjj/QMSDSDJW4gZYMBwrs9'
    'eg90hN7BQ3uvpFH8jhPFHeYH5A9NkJR1CXfwwq/r44Y2F8lLUQEJDFDpUFdzqBQSq04DoVfcnPHBrvkjAK3RmMxHUmtb2uPN'
    'HWo+GkQN0wZP9n98wQYj5MCAVwNw3zlN56sESoa8djDPBKBsrtjFycUgEMALO264AthQ4Rf/4uj6HbCvclkP8R/o+/Q4Ojo9'
    'hQ/H/lf3RGHUaDJpwdHJQ6P7Ew+luUonkxrQYwL7q67G09jSuAishfYWQC5Sk26JhvI0/VhrAWcIlF+8IvLNDe8WRhZ/uml0'
    'D++AzPqwp325ZwT1bXTFkOAE4q5xH0JB2n9MdgRZKaehN4eN7p1BLhHHbG4RxkkDxJc7vjjMGszcs2hVf806mtDgrQve9lTC'
    'MdIQmh2hOy93hNdO4Nq3XrvWUwvaW8h3tEQoikC5R1gg00+PCoVfFk30mEIFV7Sa86SbcR6hXcXnGneHgVgE/3s/mQ9rsI3r'
    'iO4LZJPHRGvMq3Tpdk+f86cpMhobWhLuezycEHWOAkz//lIK6K+BNN4T8ytMDXvi5YaXxHMvnp8HVADguZy4akYez8ypbs9m'
    'G3y14KFxg6yHqmE5aHQQCb98dQIosLxYXGVjnJqVJrR5rdaAuIrNEQuoCIUoEH5p8KgXPwxpDL5EEKl+tKMNyMHfYOE7Y5sQ'
    'K97bVaw/jwwFZV0c+hBWhS7Wcicg3tOsTPnsmX0IohnIkr5gmqqxRG//AMdj6CRosp0IO0qXLK/RDE3hxQs9HoMsrfXQgpFV'
    '7FtoCESegIc5IWya/PAI/DTdMFS1iZMEmMkX8K2osLFsRDKYBYhCaMIweZLhGFiH3RGWIxIGD+lkAUAODVVozaeTKYmcidlV'
    'mhFt/CgiQ6YlS3Hycigd1YR5uBp14Najy6l05NeNL0gTo8heHv5YXBx5I1OTiu/AwwunQDlBmXfo8p2kzVYZoXKiy5tQfmG/'
    'yDKnedMkAZbFaioMcQzSo1Z8yK2wBerWxOpIuq6H4RYBoqqbKQY8gBYlgKQHcSQtJza1ZFx+QxPq6tsuVLj7hqKkFN/UctmV'
    'N9RDFXhJ6cp7baiCyu5NPVluehYg5JfogTz4QrrSs5uqOYUkxcQVQQkA/1Y05Kw0uyYSJm2jy+vtAlMoitsNIbrxjQ9eZTyk'
    'n2WrMDdhLlsCBMfxzwgJoluXBowWFycphvT0kO1qH0dSONEQfEPYhPmtgZQv4wmTTpNyTuUOpBPAF/ruSK4MU/C7+uuFXW7R'
    '7TQkrYe+s9GTKhnbJWP0t4JBOsUEGSi2SnJzg4lKw/DWUu0rJ6xi3Rw3ybKhShj2q1a3dPEETND6cySHFylgyouw+ac8yJI8'
    'kJ7x0QgvAgIaX8RnfyAuQKK3R5e/Bfq6nmYq4IsWjyG0UzPLwskLh0oe3li3Cf4rEe9DWpNS5bvX1HFoj8NuzrUXoAHU4kDE'
    'ErDJTH0LX554tnrIJpPGY7vb6jWmIIVkDbynhEOMLj2a4laDbAjwdwRcFZ4jIbzkF+WmvYrYRPe2vUCAhCWybQMFpSa6Elg7'
    'm7Z1YPisUMCXeDaLaD+Grju8uOqPVs5dP9CMaCEis0WPHEsu7ASMfgRpNTEB8MA0wEBpJnT3rtANoKgeMeT5LmO4hCE82BdI'
    '7WarIWDtB3Lziaur0EdIA3j5MdIWOqGvzGYiLEPjMMVh2RK6LsJGESxRJK/CE+xL2NX91QzaGPp8eXV0GuG6AT/zdnA5ODse'
    'RL8Nro/eHF0fkYmA2RXsu0gYK0rGJPqn3ebF0dVVxNHpBm/QkBaaZ44pujg6/hWOJz8wLIQi7fIoYLucTyYglBY/GAusgBPF'
    'bGEkilgNm18k3yCIamjonUACmcpALCYgRTAWyfFocJrB01R7ZVwrkV5dWAWWWC9w49acdRMtNNkzMXge1LLCX98fnZ68PTkm'
    'k5lyG78vHw+nIhKGNgOT4/la4a+l8c64kyAwoO0s2XDIk0OyV2IHlFOi13LLic/i0XWXd01rVIgUyQ4J4351uIt2Np3upapJ'
    'P5A1XbNU7gBAJApIkZf9vkT8tLLhi7FSUEiyZGMZLlf2PGaBJ8mbYuCyOsveVNodj6gk9rU8xKh1PLjs08GC2TqJofzoIUMZ'
    'eL3kEd30e0G707pzevmiQvTRD5g94i+p5uHZ1MTa51j9qzn0wCf7Go06Y5RcCVkkVEgjdJTEO+vZx9n808wbC7uYQsiugrA6'
    'vXFAd8ef2PBWlbw53CVl1e3t5/3x4PStb01LDlRIvDRAKGQH6MDDQiIqHRyKu2CPPV/I04SBWECplVTDeXYPoh8JEcLDGw74'
    '0TJbgBjshtoImeeX54/w8JBbJ3C2UmCEw2HXEj4J4XfpIYdlSo5ieF19DqsRKqHPVNkXaaAhEtJJGzCnRiKUgp0pTFlMGmpr'
    'TeWPAMur0BUEAkPJJBgnWbg0qKWSCKEwR9ih1+zMw5uFZAl8RPzCvwBuRBVz/YhbM9FTS5oF4dGecpOnTDEEkIFSXRpCnIFc'
    'WZkY59Rhph8NJ0RxQ/zQpVD0IF5BqxDsQIa6qI4HJY1Xi6EEaxtk6zoZADSuhbDjWd69IrYcx7ouj5FSAUjJdqrTx5VCJDgX'
    'FoE0GTlsTZBHd0qlZ5R1uiy0MG4U0IboL13BxZYLs5CrUsa1EXy2Y9zKu3e5nFBxjBZ74dt1hDgiSrJrF1T94pNk1fjc70W9'
    'Xf8QeGE45PBr/Wt59+YiiWYpILlPXEguzkq3X1MQw5LUj/myBohSr5d3STSRl6mAuqwzuing9J0i4/ooY6zDlvs7nY5nj95R'
    'TG2Uh0N5siiBlL8bo1psLuByLKrHallddYqcpeQoX9Ls8wK31QUXj1RxY4sY00QnEruc6Z7m2jrLMs8QDBWpXm0hPeoSvxOn'
    '2T+87zAmGMUQZgQ6F6PZMTBJadlXMQL4pYdtEw72bIxH7da6lGrfU2L8Dh1ey+GYuNefz8+vr64vjy6+Fu/xpkFcugW2UfNY'
    'eMO7WpIJXbgKSUfPIIPVubwmkCfH6BtOjpFEE7yvpQ5R5rXas5nUUsa1vFGXvhr01CymCSFynKSQRDPKIkUMeGyFjY3XfIWp'
    '56YkQi/qyu9TlE4fkdsaAYN6c4cl8YpN3hwpGzxj0fgymt1i8bJ+osz4ddAMv8jS1QoMr80OO7xyyRH8LRxvyRZxuc9NZ0lQ'
    'Ra03sOsFVRV2QT4p0SeKllgeqn1UwtIujHcaVfBZnib4W/C2LMmaC6WC/hVY3dGWbIvciE+z1UMKKxyNYMU/srqqXuWwJipp'
    '7xNR6592+G0VK8+Yvp+vh8Jh1o2eObqxPgJn30IWVfm/UB87il814OCXzLzisIR9ssWxW8JJj5T+A2e4NNlouZcYta2ttMPt'
    '7shqKE8nhl3aPdJIOLvyEGav9uldWXjU5fxT0dUIXyJDh+3owJhBYZhf1Tyghj6q6/Zrt5Y4UeAb7m81Vhc8X6gyDeGutIJQ'
    'NhRZP3IwzP65Tln6AP5M3eGqAz0vZEiA0S3YigPJXcn1PtRFeFpUUigdyjYmFC+BLLzkYVN3aFlRCd3Af4iXySd0JjTC5+qv'
    '9inytcR8VK9yOjaj37KuTFhTp+Obj7ArrMC3NDhlx1LRMi2w0bDhVPqNcyrtCgfonpil6h/nToXmoPluPAnu7lSIkDS7f1ip'
    'PAgj9sESzBk3XIIrJn8jL9nQfgWDRpI6fjxGhS/5hQpvU6lXFHiExUy7JMEjpJrv0wiEb20MohsYcerT3QCxHFTb/e4Isfb9'
    'pS6nNJeAAPzTKSBFRIMV8u1LIthqSJwbfGlRuMrkkeA1JkPK+xnKeQQpg2KR6BjqbslwLzfyOFCBMgNOeG0DiV5xpflH58gw'
    'vgn/IJyPYlecK32jdKlSwPheAUejBNIJul5Hw1e7H9xI5sjkZtCnnPkVTS7rBZtV+H7D3+6k7WphKZTxamP+CS1RTrEWrwdp'
    'hh9TilNJtIp6sbBe9iGFYqtPwx2bxJFIbAvpyVUbzpOnyl1Rpe//7jr9jSr9HFCdzMMMuBir7Sj51S1qkQCwkffRxUmgTa4C'
    'MTV7TDRxkpAQPvUA2Wv6BYgiOwh8CURvyhFF2NvV3VfF1XQWkJV5yhfHMDHgOypll0WSZEBx9ubrPES501qpOYVST9dZgpZp'
    'rUBvIGlZ51Ec4RnysxwrdZh60g1h+CSl4fwphxPG4zswpQf/s2d6DbMqXsZO5Tt6oBs7bMyOZmXx7EkK0UovIwyZXmbqUHUn'
    '9XrjVdb/yxi8GYWFnlWl9bmXgNN264ScCjPiT2EZtgo2UmN2OH1GY2jeiioFhtHAYfHyU0YxVM/keld+npbuHgIHHhQREleX'
    'sqL/ADokvBKVXvk7/itdvPSygTrMiwc024ywSTMNLbdMqbFWyHWpvFAWkEkrYQB/0+cUWaTre2fepKzfDHXWwFJdROAr0de4'
    '0sFpmZw6UeWvpWCy2CRW2fqvxIhf+cg4Eaxf+dqztcjc0oSK7C2/DpXNSgk7R0Uq9DQCu5o8KgY3m53YmrqStjarbdzS1exR'
    'WdsVh7tgvPQudOvxqkAtF+sKYqAJlOLpb34tO/3pe/XpX2aLahuYAezFL7qdFab71Kxf33bjylFI/sAalb0t2X+nsBnx5Au1'
    'h5TVvEln1SmpD0nD10sepsZHx7DZ9RKSzI9161tJvmgI33boh2FtIwzrxRyVqKHRR71xxlOvXjyGk9OTDILyKOAJkYFvrkzZ'
    '2UWJgzewiyb+mg//EWbz5s8495NzwYegmjH0l4ew+8l5STRoQIGNwvNQfEHsFK9qhl+yeFX/Kdxrtdg6P19PUS3QpAUzxHqj'
    'aLsjIaj9WvSaOcyNlOHtZgqeidIyH7v+Ptb59HjTugstiuqX6NbJihU7znLybfB4uPDILhukiRunxTmSeQQ6bewkwIuNUr/o'
    'K2m2c1jsmyi+8ObVviXWgE0nEwEURDoxcwuVAqlX0SMteiCoWZs1hUsCbk6JMelnUpnS0FHhxH5HdccpRl1IVDrdkNG+UFV8'
    'fc31bkodErh/xeZaJibC6cWZrnYUkdc0KWojkfhWU1MZCVqvIckW4wZQWfxOXkDTeKHZ89F8WWqNKe8tCt7fMpQEppm1+NHQ'
    'pjjyvELfthBpKrtvasJrWtKJqQvbSy2UCLaHCI75FdmjQHLR5ofNfLYZp0kuhVlbr09QvPIJX3abFLjXZeWmneq6AG1vlIUB'
    '03iO9UGOhw0+EZ2j4aWBXNn/UXcj2Byzh7rKc4TpgkIjQsEOXzuqI0oKacgQOPeDhis+t8PO+L9famf848vB0TX/HPzt+NT2'
    '0A9a891d0wGQzg/0mk748ADJ9NOQzwfOG37If5rkYmmYHDKC10GQ4u/jyTp/AGJDHthPs1FNvkeX1rkiAQ5vDnIhbKXllCIe'
    'k8QIm+hJSZwxpxTxdAYgecHnXabmBjVbXD3EK+/TwxxKC/R/DQ1hg6m4ozIF2Xj5UUSY5JwnHKypWXDejBMBcbxuEQsU+Gqp'
    '5OiNpkv8ygG8RLyVT/H0I0rLCwwEN84+qzAzTAkafgBHi4kpRlN2JIXtlrKI1Vh89ACcgbtcAlFef9/V3wqmZaCk2MMyvgKm'
    'RZzExZOTohTQFzrtAtG2AX7hxl84cKEmnaccoos9/dDZf01hHGrCR852bCMIsOplNAHi67Ejk/AEEX38B4aoBhL2pMPAIKGr'
    '4dGhotFgwK9mkqYL/FETgX1usMjdjU/mA/KaSevi7BbMd1obhGjgxHErBmlR4Vt0tJb6a1trFBoeu6+3VLzISNW4uzbROjxH'
    'uZQEfv3wOS1W3fQAjJTzMDcDOEjv5TB1KS0DiJelqp/A/KaEROutczw6X93zDyW7P4VerVzTFLiKqWCLw9Y+UU0WcXsFYAEu'
    'fwCkf0ynxOwLKXqcU1geq8/oNqYF3ztXz6HURtMbBek7rTsq7daUZ8VAFUfxcoZiGw7B1MaaCFpl+bKJg2S1hdGKYY4BHLF8'
    'cHSQG/YF3c45YC7UMZQqJqQ39GKrUwqfMVoGfMQgKUqtYta22Fu/XnYbb4OywPVKpYxZ7EXmQhspQ7gF77yhvSItCR12ulCl'
    'zKIq/HYOW8V7F6eyuGXSlwPcN1tliIvXArcmTRmUHmYayBvcsNSfUca9ns/HoXWsAoshz0f6eicjp82ZoxaU2KBuge1Gz+Vd'
    'AYeL3xTW7y6QtiEFqUZWKSzRXeCYCYXyue4GPoYJuHdsNXqrJDC6pxHSYPHORsQthwqkPLQgJQJOwzeUpwXQAsyssAZCasQe'
    'U0LwDD2z0GiKNBT5erGYoC2jiHhqxDFep6G9CK9tToKKAL5jiLa7zcxEEG1CADsggc1BoN6W++GVENTI3h2qDHNRSoMQFVet'
    '0jS2atsW2i4gj9Okwjop16HKSC10OOW9XJP3QLqMWP4SAoxWMTISg2mmJ6Nb7TjRBSouDZMMLSIY/HJAEtE4WO373IinO6bI'
    'UxKEiCOop4QDLCdT20m6Sr2L45Odsw+/nbLymfJuquRZxIWJMLMYMLY8CAzNoyHIb4N7wPAPgX2fNaXQCiE11HTiLIgEmThc'
    'yQeLkQLqUVEVMAHR8LmeyyIwIIVxmgpk6AX13oq8IFz3JhOkkDWg2fEKuuayfOmzXEUYg5UV0XJ1/IC2fz3wJZklyMrPDGKP'
    'TOK0zClGUNmoQklDashyAStBWewMSy8mOUZQ6e4WuUp/zlScfBFEnQrn3mpON+Qy7Sqlc+uKlNjkwqMc8yWabZeIzchQuSkp'
    'WyE5Gy6jk7uzfHaqo4o0gmZut1ErTfvt3f5eazhMeuOD8XjY7nfTdHeY7O5242R/Px2N271xSW63XntvtNcddZNur7sb9/f7'
    '+932QacfdzAzRzza74yTg04rHsbwBZ7j3mg4HLa6u+N+b5jE/daGFGzDvb3OeNjv9/fbe+mo0+/vxclw1O7003EK1Xf7416/'
    '1xrvHrRau2mrv7cX9/Z3R9DdKGl3oflnU7AlMJpef3+8O+wl4/Feb/+gj1nhDvoHcbc93h91unGn29sbJvtJ0t3ttpJ+Pxnu'
    'jvfTpNdpd9P9/6YUbN+SLOzZlF86MQqlCbPCuXNzypxN4Tonou9W5/7ivF121hblx1TMhPVNCZY2ZBh6SaKirZNlPJc2yMkz'
    'fminrv0KUJRgE5ZAZQmLJDB1ypywJPWOAXD1tiLpUJdN7XSp53MNGYUrUgy5xb4hn5BR+5k0QhJqD3DaA8KMrIRCDzFnZqZw'
    'VaaB/3dK3PHiHLoVGRjotZPLwdtt1Y35vX1//f5yEHHOnoE4ScyIktvlB/nmZB3eFtk6zP/clBvPpPLwts7lUd7dt+Tx8LZK'
    '5GHpXl+QbtcrT/HhbUi4a03oueS7L0vT8ZLkHMUsjxIJKzPkSjTHdjen6uhuSNXBTJIMNSRvVQyRXYvqaH+wc0rR71kjxwKp'
    'yviumCrBzsTLewp29mzaik2ZKgJgIJfpBd5TVyauKOaqyJ+2zltRmZBiy6wWbnZ2C9KyHtqHeKS/DDyJq2yv46HSMVBhvS0O'
    'k5WpAdvuBRwVM/CIt0QxKEAR9Bt5Q/JevL4cUD1g2Xbj7t7e/l67m8Au3d0dHuwmu8N+mrTGB8D8tA5Gyf5BV/KU35uZ/I4c'
    '5HfmFb8TmwjQvnh/RY219vutdLfTPkj2Rmm7d9BPkuFwv91JUxjb3kEvjtt7cau9n8atg2G/1e4ND7oHe729dtLfSw7GOgsH'
    'Ja4vycOBIUCiozdHkVFOkIEGl5/2D2TKjtPB0dXALLnBxh9Tarwb/HbkqUxvW0aN6rIZHytlsLaVKaNbmSmDK0Rur7LRTbrt'
    '25lyVIWKsEH/lc6QStf8hwawRk105FNgKVJH/FgSVjLwhEUoTVjG5qEvVdYACNDosRuhTnQp2uDZo1a6AQfn8mkxz2YrNaSS'
    'bw3ZE4bRq9MmvH5/Ff06+Dvi1Bc2SDwUhok4SKLR+IaHK56/3s4oYiViNdlCkh4m4W75AX/PP3J+xTih0WovCc7sKWywojfn'
    'v5+dnh+9wSGUZhgR0n3V5++YErqrc5GU5YKWAbXYYI8dQAL51mIgxTvUTZgwVhaZXFfHefF8Dl8j00yJ6tLHRFxCksVeKN6S'
    'Ct5o/EZUuivwGSW2tqYpq/QEIo6CH8qSilnWr4bLrG1MKow2rRJSXHEvH3SDBSchrOEQFUYuYcfIzAZbM1pmpo6DCECrxGo3'
    'KDXOLTfE976TJb63tSm+5NuutOuIzToBI3JvWJlKZMEIY7yBjWsIjvye2FhDxSL5zSd7wi9fy8y0ZRkbe8jqUX7iFu3G7G8S'
    '7NIksOYDOOiyQcy+XmK3Kn1paMLQeToT7TvDREdCvZrobkxdcPPY0Y9MquqOTzjvLAyvwIqOuoVf7LtjqkDYoczGJ+FkZrqg'
    'QQF+a3mdKTt+/lZpx/89/dIIH8o806pc0yi182bnNCyy0T2N9Du2G8X38VDzfvIsfzHvp9Ar2KlvdFMr92kiOVrGTRR/A88J'
    'TNkNPIdChS5xKh7bpWaVnmtXaVokBMp2AA4fCeZXnr+DhxGXqLaSFVeFrpOd/o4m9hYIzUCvtNvQYx5KpOpk+wQ8R05afPuG'
    '5lLo5x9SQYgFdHCJ6BaJbpNwv1FuRMolwze4k/Q+HqFnLKehta5pNPIXT0fLO6n8dCTLhyKZs6kb7EM9KY18Gz1l5faocHz9'
    '76S2MHOiROKDnU3T7DECYEcCApWEmTNKl1JmmyoXJ2/FaAF+DskcEF5V8A/QXcfHCElswY3XKPQdqKzBFRbhxyc6TlGmAngJ'
    'QWZFT9Hoz4SoyTsRUIjA+PCvX2aBLwgV25HQ9ixnQwW2O3aKoraefDr5pj2w5aCfZ6yzmbq3VWc8E5GfUyt4kbmDLOmjXhHP'
    'aGtAyXbsk4BBpOwZdSvMPttXk/6//eY/5sglrpZcQAQBtJBdstbQp3K189xwNJ50vvPIAil4qTm45zkhbDzXVMl8w0ernmfE'
    'UKk58xPWd9onydv1fvTkbXjdNEX9wBEakjfCh6jaGhW9AYQtaWHVtBQojFHbhku4uIUW66hOaedM1Ren5ArlnFhSwy7S9eJx'
    'Ik8tikchXLhWa8BNafsbo+VtmqGtdgpdG/e9pjhmY5kCqBYMTVdt6dRm21YEUm5SZmzqjbOWJR/kYa7wAXiw2mbYGIIoPTKn'
    'JWONqX1ZAiCHfaKxOHZFGFxaue1/y2JZ7tu4XIBKOeq3cYHk4U+HmfRrJ8VpBmeHMBdR4tL7y9PyNfsWjNJOhqgKoq0h1gI3'
    '7jMr43rqe9pVnxbM6gmpObmtk1BJMFCL4iyEqW6oRkHsgj7KNZZg3OQFqMAbFja5TGZpbFtZ+g6VQqIvmp9NWEQpgwKx4Dwf'
    '/gMV0+kkARI9iYeOQoVVEMN/2CeUik8DX0rCWBnJU6EAUWiSYHT20s3/CWIeeMpXjAeoEzSJkRqzUSGVa65107bJA6TxvyDo'
    'AE5lDlZtMWoqL0Q9PIKU7sRV5tZdpprPYG6bw9k4bauJUb6cT7nsx3QZlaGhkQGG6cBgvuRT07tSN4Iv4Rulcfp044/Ww2wW'
    'sRdF7t99VUHWp9TaDRUSAXtI1Lwrbda8PrehpuNoIwroSNqlsDXiYmNp9egG07bqlkXI5trGKwV2AWnZNO70ZfbZIa+q48Bu'
    'pTRFh5mdg2neMeaPlIaxgUr/oS7TA9GrFbxNp/CiSNYilluG2ekNQroNMl+cA8f3d2IUreQXnpMZwyskwBAWZSjMbO8AsnCL'
    'PxdILXYrbE45Utb8c9bNMmmRCApa1sS2uUeKms0KLw9v+n+5YtMMfV8WGUeFDxRmDkVtTCFPSIW2pTJpCN0WbrBG2JRPxCsm'
    'FMEbPtO+hLOKeNVpRSwNTmmKEbnqIsRlLoEhgSNsMqxIlWyVIa0UOOojmSnI05qXchq4TQlDEr4gCzwHilXJTkqnU5HlpDK5'
    'ifdsdpPSbipSnnhb5zypSHViugxV9fydEqCYQPsjuVA6OhlKaeOVGU68yhQnzqfq7CkmXCpyrSCnoaMV21Yibs4P47zDdHQm'
    'M1UvMEU3pZzQnZE+STEOVgy/jYyD4DdkdEBkGEyeojrvhofhbkmFXpV649uTYmxsFnlgO10FFjcTVlg+BiIkc6jnWEiAUZLg'
    'oqhkJ4twm0Hw63aOPjY69bZL3mBX1QdlZYI/lOJekuIPjz6Zu21zDjYEjrStkUyyMpoy0qRZIW3MkX8n27yCGd4zMku5kd4z'
    '1nnBZuu75/ostcILymzt+FWVZd0z3RTs7p43sdNeNQ7qkeKZV0FyWMpw+hl76ELOe3GiysUPivhQbNHNwmcbWWO4bPFBkZNC'
    'o3RZqUKoGFlhgAjbeWcig5n6ArLsoZBli6KtLCiFWyRMqMlUl7Yl8aXdmNYyUYNkNDblvBFMiDVIxYlslf7ERpoqLmUDn2Ql'
    'PwnllndicYeF3KB2v4VY1vIIVQHZmM9x+Q3bxhhgWXlOW91VpyVTmMbJZrzfES0+dCrzBRHa0DFQukB3Th7oLxzuXOuUcXPx'
    'sn/1/if6nFPY+Lr3b84Gw091N5OMHQNdGdKzvb6kH+ZxQ/bf2LVnuLnkXvIER1M2krN0OQgcJ2ohnkufIbgKFY3bqvOcAKnz'
    'UZTV3Fawc7jy8sDvoTmxwKvMuxHqp2pW89l0GqE1s+qGnsmv8EJXYGdjKSdHmQOIZhYY0jSZRRuqC9ah5g5xjqvEHUM/sUGW'
    'eonwUxYjSPwVLZWG+y+SGBcUheNI6Y0YKn5lJk9pYiMwlrLihI4GxlHlCbgtBNyUCOpSZ2k/WZ1Tqe0HlfTx5QC0Uwv9IVnl'
    'ednvv0XOewkKBF5VeiPObVQ1s5LsSoXUSp6ZW8nQx5lqutK8SN2iqZY0Q3mWapUJgsLI18Fig/oQwhVNdrfLyiMRWQVksJMD'
    'SRZEYLXbK6D7LF4Ap7OKSrVLL7ioLaOq+rxWczBIW/G4VqymKFK5Owvz2DjQP4bmBTol14XcaSWxKpmgX+XS9ByxMQ+Rjs7B'
    '06Ydi1l0RAodoSRcLdM0VD4KFaB4EY2vZvi2IV68H+nfTYPZmkZ8GxPgbcVkFNiE7ZkDz9IslCRboOVZrHNZgh0b0GllMhJK'
    'VD6bQsoYRAmEAs9IxBJW+V5JPdp3OCa0M6IcJoeT9DYluCoktpIbVwuHjiZcpWcvptAxtCpxkmRk9T4hU32MH2Aw40KMiIqm'
    'H/JLeeaZANksvAOKMFhT+mlD/iLa3vFoYjZOuC43PZl1GSCz7iW+ukJuQbpFycGYpMpwc1PZ5h1dYpTow7heiUXO94LaS4x0'
    'ygFMBsdIc5j8SRzQgeiU1T/BPFCqh0jycKMbZz1wU924S3JXuESnOiWht8V7cnduIQza9E+vL9L0SMAagVSV8oArN4UjbiE2'
    'kujYnEDZAOzvAj34qWSRN6cf4nnkqwR10ua6kn9fVdIbF4nK5ooRc9VETWWyPQFdpsxE+eEpJ92N2vu0qBRWUdnHbUg6pBLJ'
    'eLFle8BoLAMpk/nFobxISpU9C93PA5zqgfcNsZ29rYM7e6FXFt7ZMX014zyjWffWkZ6pcLujDdMKXgQy+LO07lKheF4c/Bmm'
    'YrmP6jjQJdEmN0V7JrN8M3zyhljRFchJBXTMZWxRjkZ9l43hsm8RP7qkJ78QTVqAR/XhxsTEvppAwWn+L480LXFBz7/u/cVr'
    'S/t/niThAvzuGfaIgV5ouhuqDikt0P9m+4DWd0Kts13QaeVUQN3onSlqRcK/sAbc3yqbiVAE0iTKtt04EQ7UaPslzepELhPy'
    'p/bS6WL15OkTBJYrYQvHfDJfFS3rzaQriDItTZnVCJCSuqZetqVdZppqWoRNDRLPWOn/DdiCmmKM5IQTcbIGuPZmGipIOWSI'
    'L+N13dFJxjPrM6qul4ThJFw5ANJDskGlAhgpolUgpHKkTcOgjQZRGibcoCS8ucvtVoxi5CbJMrjgCe0tp1X625Bpe7Tb0GsH'
    'ux0UrZcEoy1DZW/HpmwGahuHlAiXx5Z00lBQx22j68JA3vO6ZskoIooqQjy0fHuD8riZ0j+YlSBmGMygLOL9BimuEMNch2Bg'
    'M/F68GxQ8mKXfygGuorZ8YfVr3qRnDWmYG0VdOp3jNbMm1skZZKGqtLElGyoF5jCKQepBoqiNx/n0GN009Hx/79ItaiiQa4o'
    '2qBhbRxIi+EyW1lxoW1jP1oX68CFZjoDlPy0BEohn1Q+AwxqV0hnYFauyGkgDrjSrAblHCUZNVKTJMjKNaQxc36DErA5ZssS'
    'odnQw7ViNE2mZckSo3n9SdnNszH1tlb2NmtesHsXuRoKVipWEEPPiGv3vEG29I8WniF31ZbZ2XSaJhnADuPSsT+CiD6pc295'
    'ZgyYLSmrBlqp+YydOoBsfVU4TCDwZkjtcQJ0OqVoq1DuuTjz6QJJsIo275WHm7dDzRfDzHub48xXx5j33GwExLGaEeft8NTG'
    'ZxFwvtjTM9HnoQiFdBcwCgRMA9izeHEb5U9T/J5btgvp51EKxPItNDegIOXkR3W4IUcA8f8YKspXUTNF1J0sN7xdCLk48KpB'
    'nJmXtwJ3FiPX6+j0YiqSYQOGZYS4hW7RIlWEsaSBR/kgLt+gqtj7Nz+9ObkcHF+fX6oXMl1EKQIoKKuuNg0So7+lhaLSVaUq'
    'Qv0fi6tf8GTaLsJ+RYz9QmvfHm2/4kza4qzRAY3pptAOiatogJV8RttrFQK2o68h6fctfzjXZc2NAFHmJ2f40G12mXvWAc52'
    'BmK7GJ4IO4kYOkMe/lcZS1pfvG48tVwyXxkIpDRexh+KqHFTgOVdSTQNs7wbaZ1tA5235V2pk1RU0s9GIV6su6rYAKYPFY+U'
    'HOCt1iwveDvrXdFFrl4ZvqTgm+XGGCgtpWINuPnmX3z0Vp65xAWUxRFXMdEVc1KMeG6zBRwUN/ScWObiLsKKpS0v3XRIc+/b'
    'YpqLvVMS09yrDGou65QENS/TrlcFOlcm36G75wI3NkIVumwMlf7dQxSXxmD37CDsXlUUdnc0QNkKUdbNHLrzsUSLB8BMFEIs'
    'BCg/LbCoCqm+9akxfZaVrz5KEP251w0B1nWh/4YI68XG/1CIdSKHzwRZL6eztkgiA66TEdzCwCtHFCiLtc4xuOMkjh7mMI10'
    'AjUwDPgoneVr16PMFur/cw4YizmqnryzDydvTo4wxjrIfCOA3jJeYWCPuYeTQb054DdymTRECsPOHdgh2McYSbG5mMQrOFun'
    'mKRGRG1AeBB/Cexprd6cxjAoaBgLSGuVAlNkBJ212UXOcqiuN2wdP3/EvSgGCHOK3gw+nBwPrrTmsBi7AVBwVatx7R04k2YJ'
    'GmWQ4jdagfgLowakzxYoZLR7rKX43G4lFS6mFM/JbJE4z00N/uUv8IfuL1ufW90AW+/Uy1ToYvqkgxdzHK7zKEtEX3xhUS9G'
    'weB6riw1o3AuoQTX8cV7NPo4ORuYQy0NNyF7lzgXjRbriN/VjNZOzt6em20Fos96NeQ2joVOUbcFoHRDnIUO7tlcrme1G39n'
    'nS93htlsZ/aYgaDdyKcZcoqNxj/XgPiN+8U6XIwyAcEAb+XWKzy5F9tc/0IziOjxKhzlj8Fs/pBiZH/4sZ5l6OCKx1Y6+ihs'
    'g/maMjSGeHFyMXi+G6iXLpdmPcDns/enp2h293klWkdzCGy++3yD6ewx/OJfHF2/w6B/EkKH+A/C5vQ4Ojo9xU/H/tciHlGU'
    'JrzBQZA3eVJ167bmsBRdnCDSAGLcwl/GPnoP7+xAza9N/Pk/8JdvuA5bJMy4y50P83T5yIF4ioSA0DqbeeYwmxT8Er/kBRow'
    'pCh/FK+7Rhye3J7UGr3B5rAyN1Pzg0IgFkAlvZXEroQ/xWsyLIiXyXIK8yX1Le7zEDbVQWLcaNwGKPhibpTViwFTFLBCSQks'
    'VUTt/Ip0EIER1yUwt9OV+knf6pUEuzwLiOc6yv/Zu0zXOSuV2WhCJpZm8JFaCNaMY8JJLa0ILSUdxEQqDdN3Viiz+JpCJImg'
    'I1IMB6Nqmqo14lekL46dCURxHFrwNfOJlOhZ665vigzYr5oiK0Xujgm11AjqJLJ2Gg4WCbSFIGfggBGVpCbp2qlJVKYPO3mH'
    'TCvCfFzNMh0upCJxK5ECipKReOXZSAC5t4hkgDBxoxUYGBUFhVADZTEXHH1ZFS8kUqE4vBDMBCH96iiJvYd4mXzC6NgC92CT'
    'i8p+eZrRb8mDMo1BmpXoT6Gul2Q7wWGvm0fL+zVa/l7Ql5q0DUUjRQDxfKQgzFVxqwNMuE4NTiKKAovkiRxk57jDw5q08ak7'
    'nirKkeIeYStapD/YpjLfsHM5ShxALoZCuwEPY+l11f2FE2rOUI1j602SzJjvCGl0CnVEC8U8tYLGdKX4i8wVF7a54xbDG5qK'
    'KIQEojn0EUUI/SiSfKbNUXJAq6snVGkPPmco+uJS1begkL+mT+IX7kQmjai4Th2FLo8Y9xt9qXN87hD5ZT7f6xuG0+vVKT47'
    '8hcTNGy6R05L+kUa4dmPyLIOWHSUJyZp4zHLEYkbv1y8136UAFph9Yleg5jAFnl9PG6V4aWHxK6JgDxD11AgdSlQwKXwXNIq'
    'Z6GJFtFFOASj8kVTHokw1xhJGOa3eUhhl61nIv9q0zuSGXQnMZ57ePP8D0AdGMAEBF20AX3tZSv8gmcj4B2eYph9dzJf3c7i'
    '+xjpppBi5jAolM5YuMg4duFiPp/gTIScImPL54/qNzopTbKhep6ageM3BZvfNro8ID+CEhYhev/+5A0dOk1FZG9/gA+Nm1bj'
    'IG6Mjxpv7770v1qPuy95bHe+3t7+1+0PGPf5/cXF+eX14E10fHRBoZ9vf+g3e7c/HHr9XgBCYLvTbOFTu9P6Wki34RoPi4x7'
    'NfFXxbshZRiwkyKpZKDkdVItBAUJOyjqggK/3FIZPpSal6K4xtHsxFhEqDgyD0Q8hmNHfvpTyCN0+KWlzCB4Iwd+9ydphC53'
    'WdPxJmuIKuiVWGiOOLecDnEk/6p1Cxp3ARCAuihNJLWiXL2Z5VE8BCIL0kjhUmpJlmSA35ubKLEumy/JmsYE3s3HOwk/DAmC'
    'RmN2RBBGrrsvvd2vfmBXsqMtujGV2Bj3j6x/vThza+gFtcpWE9ltGRMpa8JUyJXHO1SE+LHj7A8c+sINoCa+yT2GXOu2+0uk'
    '3aDLvUvkO4GMj7N79CyfGeZOiffYEf41rzGfzuDsww5IEfEwmyApngN9XGaCpGOz12ifkeX6okOd2JSxJvDOBh8Gl0Bn2XRV'
    'pv3zrHgVHvpgCOb7fZ46ZwKQPlJgK595zp+BUc6Y39XZ/pRhiDFlK6sfMteBkdpPACncmlpxQsmN+0Vf1hGTT+YWmDxjkqE7'
    'UOdHkg3wHxM1FqRR38HClqC8UCwSSpEjFtKBGC0Ot0Im1/AS95NQp6JIK7guV0bMQ37fnOCRUytKnbw34lXzKjq5enNyWUPm'
    'g7xVkCjRwzpLlDN4KzANc1QRLP8/W/NWp1Mmo24zPWYr50s7k30ob5cXgXGl/G/r/lg+nf18en7868bs9XFI98oIiXHyDCwu'
    'B7/UYhMW9EC34X8K2558sRk4sQ0cVQvvl/5CWPSt8DIjtOmKn0LKTw+4Ok4YS1+13XkKXiycxNMhyDn5IS95kj4G9CObzQO1'
    'qIHEAP5xL38QHPgnzkVUIP+bWc5PI/FUhDOqilAK/lOogIGQkSOrxfBFPZgrVq8stZAIjkUE99bkI4O6ghP8s8gch1sum30r'
    '3Bda+e7IIdCNgbrCTEEZJyh8U4efykVacTehz6PCjUT9tbo2wqJNPD20DGxGTFHnqu6tTEmh+ypeqRjJdc3erKaNtPe2pC/z'
    'iitO6tmML2WclNOmHffsT2HVwf1MO1UchtFgRZFiy7Yyp2JFzZY33TKVNlkax2Cbsb6YbVFDw0DHvh0pQaNR6XiC50ejbiUX'
    '6VI0VRFOkJLdOFDYUFRyhvNPs7CgmwDuimzoaxpTHSoB1Rwq4XQtIbVTJXL7L4Y0QwHaeACOxn822bBqgbweIslORTqgzIaM'
    'w5sgV6Lo46G9MO2wuKIXHxUeiZgEdupnqfI9FjeduEY5RpFjcZ7y8Eo/KFw6ld898Fjsn5F6mMIpaerzrQT1T6FJPQt78Rsp'
    'p4FDG5r91p30p1Bvyoqmt9pZN5uKYTeMCy/GbqHQcTMLqlCfLPkIxbQ6yT+h7LLiqBmojhK6GyOrU43X3xDklrc/YJRKEEhb'
    'X29/wPwV2Ea9VCIvqyjDW1J0y75og/rfsg0pR3Y7VFeOeSPIbn+AFUBhJXJAQJoaJx6mQ6ygMh+nXLXJGQngbG08Yq60w9sf'
    'vFcCCvDj9gfxgqZkvJDjbKYzusqoWxTQWjYjiAqQFFRcyjc3h/07vq/+t9f63G/xf2661miNTDG7VdqmNIaKhD5TD2xCIdVj'
    'BrSFY6aRCUB3hPSY0qRFyhS0pu+Wrh5idLOJR8t5npNyMd9BnjGly6FcpC2BhmGgpBBdUBAfFK29NAfJOYVVgCGoBkm3+AlX'
    'FbjoFEpSPmEKRyPNY0fz9QS7JDW7FnSVFyhMsCmbO4IZzRp0UYUkEE0WhH4+N30nFqRyNTtBl+Xl/JFUo4ASFnDpIPR3luvZ'
    'jkgMJ/YpXnNTmpxl3kADO8pnYEov9WIYfoEueIPprKHoJl2NdkShRpaUmzYYzUozuhLcENJYFeqU0yC5nxAPsI5DeXxUquJc'
    'qamb3cO7JobRWtbKUgs72gJJUyrpEqsUWaPKTC8SgtsfcBz8S0OPn+X+EQSdX86kbp0fFTbf/vDVAkxRr8hhQequshMNasTY'
    'DA2nHuMdFpDURKk5ETmUarON5GITHUN4W7ouTcHGRpcMCurQWfpCmbo9WBN0VF+8eH5YsuZ8ST3JYRZIbEC3B3jvteVxVDK/'
    'woLSUBURt2ZkrDOVwt6fn42qVZgHIQoaf5rqLAt/7vSQuTD0uolgbhgGV0GFlOq/qNXk/UQmNbghawh+DJUMG04G5nBNO00l'
    'a5EA4D9bHqiSAKjhofVEaF9+6PtFexQVSWaKyqRtIqEXApwrexu+QGT2/my+eoscPU2j7KZQjJRek4kAiNMVPfusTbTr/tlr'
    'nHhyc3s6LSjZQCN6zklbgXFKMHA8xfCBwypbCmHEbY0FlqZ3ij525erbclWv4KDd9tgcZIZXdlzu4u/X787P0ByJVGZ4NqfZ'
    '/UzqtkW6aBs+Iik0/UFWab3KJgHy0o62Rml9q++uxR+7ohRZn5OmnGGV6U42mYuYZ2ZRdcaDwKsg4UTETv0OeyhKmWLvRtlW'
    'lCfjk60UY8TkO9JnVBpkgZTQi3QU2gvTxHcRrjUvAl05w6KaUi6s+MOqBMMDIY/YnQix2emG33JH2GUN/6m/xn+bwlIIJdqI'
    'ywmzEKdlZxNL8bZybxdi8dkEJnCeS5VaddsqLlT3tP1egD8P8OdBoC5s+b7WYkT4MA3o0sIwYiTGH2hlQKS4maDw+APdT+Az'
    'p0zDyxZF2DG2VokZJZxhynySmZUG8HwhNc+0Ht9ok0r6IPK8PGOOiBU3GFHCWUZmeRRGdb5ewcykwaOyfdzcg2mCqYwklVvv'
    'J4QeBcGD3mkTAY/IcCgzGgTW4WO2yGBkGRxreDrzzY4+b0nfDc0SM0ZXB/LNTeuOXtZ2nRXoPnPSweEUCUsOOu2kJY9aN+mn'
    'i0r8ibRivHm0LBgfRVQbHMbNYffuzrG5kewxjhCXVD0XTROlZEzdyRnSA8Xy6LU2T2c907H6gVWbZjlJeykd5ZrJWa+Yweaz'
    '/dBlI4lDIFYbO8YCYvbA7k65/CK/gX/uNDNNMN94zn+KVxQ4Zwz0YiVX7aZ756oG1ivYE9RcRFWQswtFbbKAWz1QGJQZ+pzS'
    '67oOccLFZBCckryFgmHQUDvcqnvdiDT6XK/c9J8M5Vo6e3wBf4awhvahEtGv2x+Oz98AZ/VucPTmdHB1FUnR3RQFqE6lHZce'
    'agXvh2hl9Pf+zVH04eTq5OfTgbTmh84krj7PxdL2obvwAjctRlTOvNK/9QrOkTw9aPmcykbdoMqlSTyzYVc1h6FMuy4kk8Wa'
    'AZnu1goQi3ax/+Br/NeCw5IZiFRUYkQHoR0ZPtlX9iK6eDrKFmlgmBZIE1TCYI5cQkSVLG9P2SJ3jNaHejiA/7mXzGlpRxzh'
    'Bq0NEiDkVMsxx3JNsMYzIgnqmTm7F9lhPUzSz5YVl2ON9dvR9eXJ39Da+5binj9+7qAhivnn5q4e0Je9tnhp/7hhPx5OCgXv'
    '+Q/5dt3A0Q3HNDXw8DRcZkkD22yIkvg7Mn77RgVqUdeBnoxa8BRZT77VFX5qxMXBHBTb5VZF4bLxHDiDlwPRVUoHc0Cudidv'
    'rkLKsog0FANiGfG3GPJQSNj9og1w6KMNbYOO2sZoscZOGhTiVRZCa+FCKauETEJKzcloMNhOPu0fNCzLlfKK0iBZ1+busDpV'
    'ODZ8a6/CmjH+wBwmTE02WVEDSwUl4w6qhoTQokDW0YddebsqLj5YH9xwLxYed31Zp7PbiT50tqvGM+/wzayKnf2Sul0OzTs4'
    '+eXddXQ5uLgcXA3Oro+uT87PYP2QTEiCoxrIG4vJOm9gzoGUwc1RD3QBn0Ea+gfxuJXs9cYg+fSS+GDYb+/B37TV68eddL/T'
    'bh0Mk24rTqECZrYI/VZv1OrtdfeH4+F+N+m0D/bG44NeOkrT7nDU3dtrj3aHe6MeNNduD3c7o72DzjDtJsl42NsfxW0Ew+2M'
    'M/Ecvxsc/3rFTu5CSyo4eWahZDhmqQUiF3hRkKLkdg+iC7QgilDFHR2dnUUcUpEc4SmePxkjRUBno9EDEGPKKKWTBi3n98Ca'
    'UgROvvOiizHoeBGTLQdxpREI9tmSOv/HfBili/noIUI/3NkMqLj4ihbZwE2CQMA+P7N5xK4V3Q6MqQcjBKKNV/X4kWkAJrfG'
    'S2KY9CKe5TRIMe9JDMwxZQtYL1lMXC9zYO1kHMZlSnlvIugFRHvMx0De+mbomIiMj/EaGg5jaHKJOhJkX6mfZbpIqdTR8a9Y'
    '9VOG8Tzhg+zwbH5F9fHjEdR/wujCHbkgUl+JNTKQ/rmpi5Pozc9RnAibZ98M1akDBQPTCQvMWjCxRgz7PKVqPD68/LKbopsH'
    'MquJWMEgWpKwGC3hzGNEIAto+oDu/w6Q4Ds1wqJJBIzpfLnLM1HXjRzwAx0BfB0mT/T3KVvNKBbmai5gORfpztTijwRudg+A'
    'UFBtDOKLZbHnjsylBSiKPMpUenGIIe0KdAWGgPRM0WNXAhwrOYK9wBje3+wUIpIiQlmOQz44fatCm8IJA/CYpSsKmAwoRZcu'
    'qHOIMLZ4i/ckkpnTo+PBb0Bo2NB5tu3OO7TLQYvo4jpOAX4VW5Xa3gZih+IYaUWY/MYuNiHfdBV5/CEbIzAWedSK2hFGY6Vu'
    'Xg7wQ0VHBM3IU/R6YY4SsPmyi/CUwFQYiWE2sMOtF+CwpGgRgmU1v9rUFMpjWCFiFSqXlKSAx+DRkGTNNuqk5JgVKAq6f2Da'
    'OeibMy/9CrMR2UcN8nWF0D/NiHpgK06g8I617Tv9rgBbMkcvkU6bWlJLqTCf148qSuDHC2BckLYI67LlfDHPAW4KgLjWU+hl'
    'LXIA6L2q6Ldf1+Hb2GlOYodxaabjAPM7I/6FCnBbA/wNANzw/zb8vxNg3H80+YAxjrKV9smTmYzMTLEybg3n2OXxWEkEzMh+'
    'OptbYchGSgoUz42ctuaoSLyTsRgIUyiXGhwKk3iU1nyBd0hB8Kf/Cu83ZdN1XU5uR0nz7IKv/Mi3g3w7eGpM3MVgY/AUs0VI'
    '9WYxCSaOHPMx+PTAUXuF/Dv/WGIZfHpy9v5v0dHl9cnbo+NrYArPri/hx6Hnv8Lqzs2qRADpnk066GQ9XeTirh2z9WIepJy1'
    'YTnncJwv0U8sgP8d+vWAsg3BuTkT8ape+be3qKiWRgPc53qWgchbW8TZkoMKiKj8FGiYjP+DR45ym4lAuzTtj1KLxMUD4BcW'
    'Ew6F/p9X52cYjcevv+aPNx/vwkcNcX4pHenwwJALpzUVdmJkHYnBxKsfLY48+LGUUad9YOTvLWRK1usdhiVsvFwClnRu9g7v'
    '9ETEu8O9u9JWkOFn5OGCIj5JkjvTtbZDUcayQVSvS5JBJlciAVwRgE6t7SfqG6y7LWiZHLy6mycpgGQr/fkZaJSJE2JSRppq'
    'Gzg3dqqlLAlngZFd2s5G6r+Cj2ybyskQcopRHw4DDGuQ5XGYBVb+6jAX1CIYBlmQl0D9TijeHmIOlizH5Vzg0P0UFai+xJHr'
    'F8vTgyoEKmcc5mgQjrxEcuFjqNtVe4PVkoZnkQ41XeavEIYUZVqVgaoc2Zle4V6Wr9UFldTEqTpsqS1Nv38K+9qRIvCX6f16'
    'Ei89GdlZR6OWCi3pCIG2qGKcGkSv9UFnQqJend7Ycmay6pgDf8amPAwtuGN0zHTJ8XxtdRxXoPEL7Z9xL4je1fMhqusiIpPR'
    'w3z+MWTKKmaGkw41fRcaw8AvgIngQf2491HiGko7eRcs896f0QE1eAOnAOt1Me4GM7+/n1yenP0SXZ0dXVy9O7+GM4JLHH34'
    'Gyp/uNDp++ufkXqenL15f4z70gmdUVEnAv7ubHBV3iZ/i06P/uvvQJUHF6oUaYK5zNW7o0t4czk4fn95CTRBs0ajafxR31Wa'
    'FCCw00x3D8Tp5fAlZim1e4xmcLOfvLkK/I8zkAz1updmfYyCKAD6EUi6McPr3iVTa60Po+DpQMXD0OgHq48n8X0e+o3zrtd4'
    'c/Zm8PP7X3ymzCZlC1lvd0ilX4W+15jiC/gDYjH/26mqhpo7pyK8GqtfyT/Vz8eJ+jn8VGhccgFyRc+uow/d6OL84v0pEWzg'
    'MHDl1GL+fHFx0Gq1OPuQoPn+ITJl1gLI4peDv74/gZK/nZwhVv5+fvlrRPHuoF2JdaLo4OwIrwoApzr8ESeORFzAiQ8V//zt'
    'WzUYXYXgUaiEb81qxd4QN3VFsdzVPeE2I3R+9/efL0/eFGtSEKE83typ2DYfAMrHZ9dv/lo1coqRVxyS0SBvrW4nOr+4Pvnt'
    '5L/glVoTOf7fjn6Fgf/tb9Hb06NfMFW1gD9hT/Djj18+clHtAarIy9evjH7m0gpWX7D5gvEby/EAVnwxS3+N3r6/fk+oMriA'
    've/fhThXblbMTTYih4pzOro8fndyPTjGuldY6bXfRE1WbRov8LyTO7NeL/KbjqWg2OAq8EJeU79k5Nc8sHYYaeBLqY5ydfw5'
    'w2QkM0/JXoqerOZeBuslk4Vg0IDPaHAzicn7E4ZGSr85mcVLz04jSgrG5uUsXWxGgbNDj3lqdQxnQuMxXmZsu0OC22sv9h47'
    'dpZNL558ip9yOItzTF9ikkERIJFveZbLJw727R3/BvTXwzTX0Kq02KeXPtRfrWK87d0R8keqwjcmQOC8/AnY089smLWccqI+'
    'GRqZx1jiJvosATeS5lFipUoC5QkKVbQp2EizvCLRqmxhAxnzEJ/1fbXEafP6lCexCb8xkZ6L4Z6J4o4pHN/TlpjBqYghW56n'
    'dZ2ERgVcvbHirMoW5RRhc32Goi0RRPaBSQK+5BhTanOZFhIY9pwDp/C3G6px91rUfBV6bcsXl8qTL3rjDcX+eu+7hk8cdrG0'
    'Y6iQzVS2HsZsve921jNUnrnmAQuR3gK7fi10LtuOOJ2IMZvJ4s2xu4Pn3gLVDda9OezcBfyrc3hnNm6FsVFzd5CB41P6mp/F'
    '6BwYGXABdIPoiaJVLkRyFxiINtlsbftHSwiFNKVvHZEgPbQGYiCSnhWGQY0yiKTwgqEQxE1zU/xFSb+mU2bXy5C3MpGOHgtC'
    'S6UiH8G/xKzbI3weThzxX6lp9ArTX4rvkLEdXWg2RuqrkP6YZQ79OrCXTsikEih7hgZMThljMM+Y10VHCbUK7uKbw/izdxl/'
    '8mCZ7tcYOYA4BCb18/lk9ADH0I4wV/BQ8slF9BdqLEXT6+U8N1vDvYKRyWEDTWg9kPZhgFUM2AQsCQaBmXEweWgImBBocISO'
    'ZQvHgBQZbcunR9DS2v86PP43NPRvbLjOHA68i5o/1v+XH3hlBpNSDgwloEhTXZUxipQOYSUTRcBRqTINkqwVt1ryLMXB9Uxp'
    'bTG4mWBWlhL2S0qwNcwSgKHvBs+iJVdp4HmM1+fnp8fvjk7OIjrlJP8Hp95/wmkDAt/x6fs3le+jnwdv4ZDcHEhRVH1/NbiM'
    '6Nfl+1MQ/M4/DC6BJx5YPOfx+W8XMI5LEAuJq7zUX/EYLH4u7FRfgmRHIaGKjYEQLwUPamid/VBGsIx96pdsfr1JqHiuKSit'
    'bFmaLU482YwXiPZCu2vEl8OkLVSMopmHaPGHRdSBGxjZ7CR6ipQhJdnqYE/Nad+t0Ofh3ts8BdmgX+ZOI1UPpkZKa2oWdTOT'
    '38J2HQeWZTvrhjaauGxTsLNtwa4fKBOL4GW2Em1ZlS0t1EPX0irR7AVIntdQUZQaUdqClG07HMpExTLZ6HL+r1Sqd0RIRFZA'
    'qVuYLyTzbQnlQw/vibav0cEau60X1OhSjTbVUAugX710JbBmx2iMl6T4touvKFjq15uFjgKFB+ToYZ6ns3CxIX6hxOiaUTUM'
    '1fBZMKJm6KSyLhckTsyXZbV5vEYDtjb82dpdt+/SC47yVpj81/Q2qMBqTnhWBhiZ3bAeyLj+cBZV3aKM12jVjX5YAjf/Qndn'
    '9mUg3adxpBkZu40XG/pMOYOyIlWUMYb3h7xcxXpu+mlbGge8qEoNTQWtfOCq3SbCVVNRZyAo+LsVrq6Pfhmg0rKz1wtUbLzo'
    'Pp1htG3s0K1xdPrL+eXJ9bvfol8GZ4NLklB1l6s4/xhlKJdM5Y2OSgnmNISWUNHJbxendJ1O7ciBrKDIZH7/FKHOu1jxHBb9'
    '/Je/R++Ort4ZXVckx5au+OxoFPq8wJFIs+sHVnJmvGhUmZlhL4vggs4H1ac2/xY3FUvq5h41CLKwGj4fxRsgwhokExJ1dUup'
    'Fe6chmuhmTrrelii1de6qaRXiY7VyGmz0GoJb36VA5Q/YSx6Ar/+oHJHi8iKfMPd8WyACoPdbLZYC7GMthUJkNb26Ra3TzcS'
    'bZVsofl4DIzJVnunu9XekQ0+v2lUyed3iyr6zdtEtbD1/tA1/k9vjP870VXCRyBs10VYRtUKLG2bWCpbEvgJMuQyeSFuttmR'
    'tww5vS2w04oNviWiluY0+QPIa/z3B/G4tMltcLsKp/8IAuJ6f28UVJVdVMRAC9cwh3NUWzFetr0PMlqixkVGVcJBcjSQ1kIu'
    'gRQIisiCCInrj2pcQp6H9DMGDVOgYYGH+Ugrt1PdtMlauImfwpDZIEd2EA2VInWhxfJS2LTVsDk4LVOYk+IbcZ6YHEI1Mpre'
    'jGUVTZSDssWlrlrpyoUW1l+4pPaIlDe+WGOh+WRLiNJpq+ma05TzCkPcXpXAUznN8HonxEueQJqWesIE1R6QOQ6ZMgV7YXfj'
    'hsiLYgqQesvcyHrzxZodpP16IN7Fs1kk7AHUq+QRo0dEaKWTY9JTv35nnQI3ZI5B1uYBGqt6aj8ID8WD3c5dXU9IqZlwZt59'
    'Op+mq6UxLcNmwQ5oBoOyOibjHRZWBDKYmJ6DVILmnJE2zFnPVgrVLVuTm6rSgPJ75mrZRlAIcccsSgzHal3MYr2ag5wOXaBN'
    'EDNcMBS0lTGLzdJP0mx8Sbcm6eeVMBel8nyyC/RVKb8UiKgpFSKbPKs80UpewBzL2orQ5+f3J6dvopOzi/fXmD3l79EZHAQf'
    'BtHR2ZuIDRIvjo5/xUPrl6PrwZW8jnrjl0xYiHjKX1MP3yxlcS9MJ/9lli0oQeT2ck8WXtnhfD4JfNeWRuhDhSwpk7cqsswC'
    'pVbW1/zioY1+SiWHMbzGVKYTnVMZ3ojP86V65aoShUhBLI1pyi0akDfFpHst+U70mceonOqNEMmrdDmOyTgbd5oiQodlRwtM'
    'ub6tzdOCtIWwlS0TpUP/FTZi6+kkcTPmwQuklHcYe4YOL7MIUhb8gDaLcmczOOgGTd5di/bEqtFVBxrKSBMFbU0n2qCZUzSL'
    'sNgla0pt2FDZwnD5bRh+8S1jPopBLW7n/K8OtaU6N04Fm4DK69XioS0q69YpxDR6nFMZVOKypba5go/WHdUIofFIcKKf/u3t'
    '8vZ2dnvb8g2L+JKOtBgpgK5uBHQpGvIG+4Zis3KNONqAcfcrTct0wotNMQGF8bMdptNmkoR5SDfw4R+/XhIdVKiNw60jjho+'
    'ai6r13WSrSpRpJiHNRCJ/bAFSrIXliVrJQNMSp6nmWUrIaDKj70x5ikFQCOLbZkm0rD/k/kAUdiyU0VaOno78WGT0+Q5rsgU'
    'lvSZFUHOtOMCrrM94F4OMB6wANuWoOh8D0hQ7+Xopm8ptolwG2xdFnDc8MDQClQrN7mwJDVtgTXcdioCTG4XDPcZPFSsB9XS'
    'amN9bfjiixZ9EeVL0Uxk7kSWJweSw6EmDA5EKY5DdxxhuO0dBbRBfhC2BBBskmtsjtgSDQKTDw8MBjwo4bwreJD6K6/mikdB'
    '3e60ppdA53fXk6+9AM+c2WyPzMUbrU3kwpRJ9ZBdYbcmXGhMiQOlKLMrdU5a3X2kHphdYWT4eFe3e/sIHahv2iwRlx/PR5XL'
    'U3DjnEPMkmhs3QCBv0xiVS2VC67yc5FDsAG4hXSvIVkt5BtiMgjGamyWsR6gI4VDyEbCPKxEQNUsTmlWr41yHfJ9GiqSn5/G'
    'iwV6yGEXOP6wZP6aaycO2bc5UyxiMXb4QqKfzUrX1eJvYrjvTEzTjRWuWhXBcXJp29VKBA+jbsnXO8OwaUdo/Fm1rwKqqejc'
    'JchoDNhlh/BTQ8f+oEYbJLHgXlYYqFvYjH0W7mLRrdVMuodNqiMNpQ2lEFomSguAyXxpIqsE+flkae5gl3D/kR1aaCWrFGQG'
    '9YHEBttnCHWbppLz5M3V12dIpGyOwaokAQqipHa2KoRyRl8NpaKANUp9pDJNIw9sBsiTJ60VlQVJUfjYJD6aLriywyaZmfB2'
    'F72wVOmId8oaRVUU1iiEytpliRkZmVLFclx6zvtI5YEmt6cw1PZ+Bd+hm8NdwNIhyFKf98eDU7RuFyylolTwVsvH0qir4D+j'
    'Yyspaii9bsThiR5kQT5lU3DgY+Jcu9xV+Os8Ey2OgCJaZ85LB67hGDUiLguHbmC2Ukb5EdUMJzdJWTa0KDQPaMEmShV0qmzf'
    'MjVPKk7gWuv3gv4BBqmpKyArhg7DIluZGR1unboUIXaMMSKJo1fsyyDC1LBHL4C7/srnqDn1VzWfItZQduop7KUDUYXdyuaf'
    '2B8HT6wyB0pjHUoNQSg2FPtfhiEn9KS1lYtEzTmmfDXCAdPekpFC1PcRAIB0pBM04MK1ZLg03+zipnNnNsdv4DwGvJMAPwYw'
    'n1wd2dCVzg40fkTmP3uXHDiArDVywRCMn2RiRkAa2L2Usilbiuj8MboDY+KoMXUiYnmzfIXG+uy5yL0S9PKi56nUgoZFF1TX'
    'tRhEukDgVc2Hh7Yf9HsYqgh+A8IiljGyKsIjt6HhhIXVZZ9szKfN7cMQoxgdWva4pne6u5o4IL7tMsfE+0ePS22kut2y8FeB'
    'Qq98QWbuwqLjqjEP2z1Vkxh2UoU5YsAzQHUEkuOGJFHzRaDRjfypCBnMtBriFLv+RmdhGchIbD70FPZZGKfpYzPfe/79g1J/'
    'HmGsSAqFyNjTuaS9oxQ7Jrf0QB5VAbC2CRFqw9O8mkYTK8zl+fQxiqqtIPrGiCEgKn75WjeynsjrH2iJglMCW2FfSJQ1aEZg'
    'UDXtsAxGteKtVb1efttURQRFx0KPaPP/9n6vK4/6x46QsXZoSDtsFKavYql8aCxBodvcYdvoXYFn47fMGZUMRoSkW67QV8Wl'
    'bYa9Wm7TSxaJ3MFVqVMkO/uM0kVMThw5yqVXBBKpE3VEXRnR01CmOidtMNmUJIE2Gp+5lLZuMVl43NH7G1HV0ZnD9wIk8R3D'
    'UV3U//uLr1QftJGyVN+T+DKZMuLjfbqkzLf6q82Bfy2LtOCw8gUrg4+HMCYh/2uJ/iX2LXjgOSNBZlBs9huHyZdtGHpClNpI'
    'bGPUoZDYcPjtUKLdWFyPCWbYXEmH78ZxcCrNbZhvUdrMrvmdlqGOqhDHTHM+3kH9RcnwCXoSbEK9YaBoUGwJ2JZ1TjJI4im3'
    'P/p88kZcQRgNUBZ7qxODkBP6lhidy6uNiLw+ODyC96znNzsRng9FWmHBKpFXC2cDWbN+TgYs54TfwPKIKWI86bWRC1P6JD7j'
    'MC4Gqy99pe8+8H2a05mINMZugAiZY8OISywPany0/cb+DIu9s4OMKuaNDaU6itrGN4fmG8enCJhC67BHp4KI5biwpPhr4tWh'
    'ULnbUcHNhOdrRoERkCe/He0n9ZoL8iVfKIIOad+bF3gnWhfEjh+O7UzCr4z7Vh6DvG8NfNKyaKGxxN+GUB6OR3QySacLU6uG'
    'BMBsEEVVM26OnJv21/D1IcV9SBXlDvNmO2gwgDFZkwa6Pklm1ZIWyp2vKc6SMMSpdCqVSyYHpuEigvfKqVQ3gSSG5AMVLMHU'
    'RcbszmUKPKaEovJLHzoqfgZLg3CgocPfsoOISa4PTbzwCcUk9TtUGgPLLWbOVAGqKqerokHEIVk4fNUECcrGgkflkG35Yj7L'
    'U/QoBXmJtX+cAkG6xgWeLJSbNEnkZfDEJQEQC9wctHAEqmw2mqyTVFVGwQT3HcphFG0XozKyW/jZHNaKpP9AZVeghjDv+yIG'
    'aRMKEwItpWcmOuNlGLYsWY9Sx9HcG1C6daRFnK2NAhWscvMyDuPGZLlYPuZMcDLsyL0Tj1fkjD5K4ZhvqjnfUshqDPF+c/ea'
    'fGNDNIMz/IJ/Es65wiF4NQfmP8Rn6VJLf16FbaYZoYwzjTIMlhV+wA2eZd5g5tfH57H0CtbOwLq3wKfQjrN7vQFFEx7rAUR/'
    'ZUMhw4WJHIHj1WuNJJRDCVFM5Ba5kkOXO3fVjfr/4Vt1b9qHorR0/eUrDAcIcoczmIgaMFSKH0RWNA4tWFv6tf/n3zdhcFf/'
    'Dz+gQuY28h/In06DTaEr9y4ulHjZpasbt/LaPHpozHLHoBMlxtowItrRgAPfPFkCHxdsYu4g2jhqBLaiSUlsrIXU7nYiQpv6'
    'bkdQOtT19ObeUS9NO2WzgE9H3VsASb5jcJvNJFvuiJ2dExVtLvOFb3LBojPlCSqFNTG48jhOsrDFBUv7koWlQ6Vc07RPVKNa'
    '+hXJUgovxB/TsdAXfuJI6p0VKCVd6RJE55VcDSMdtB5GZVpoqqKi+TORsdI/czwlK98zl1JJn5ljV+8o53EYtjlq/0/6A0ex'
    'MmJYydhVMpZVAdMFimMwp6HPVnZM0WRqZKM54Vg6elhD70Z6Z0COWm9vr9sLVNFX7YZswIjqQJiKtQ+HUPejCH0Rf3oV0lt6'
    'JurrgAdYq0QrLawM4m4S6cfD2qNMIv0ok0g/quzQj1Z26EczOzQ/EWjrmhLJWYAAZkGZjxWZm4u/QSGdExqnYb6gSdSV6Z1B'
    'a6QtZbJeyvSjAs0qUjcTBQJhG6PIM6ONQ2wmKUVB9NercaPvG1YqXF7dVOMqrFyiLIiqTXYlcTUprnpHWQoV7cVTaMZ64cIM'
    'C67LfG8RPhPJ7DUb1JG6jS5gUH2uROZA+Bdw6YAuTkKFc2ruVh0d4FGMa24M8sYqChI3dY8LNhuDBLCyzle1eDq4WXVL1NBr'
    'cYpgPDZ5iuQGE8mfq2VHUt/BOuQvkx4/iGak+KiJ3YLYJ5aFRdO0pj+fX7/TE5Wnmojhc/1AfBMmyNUtSU8vmPaaGNz8NXBc'
    'QihlIRRD8xjcyRKaul/GmPdLiuPzJeZ9w2jQTQoTxJkeSCrPdWYvArfMnEk8G/ZtMWlOeMHXG4LztX7SVK7b+bGEbuqYaQQh'
    'Dy0nhrEgm7iueIv7srh5yvBS3OaqO1bxTpEIvSwWL/AHI7Y9G43IYKf/jwRLa/vPxuIyhviygFwY+59EDz21d0dXFIktItN0'
    '/9CIwxbYRTCSmVuI7jMNhrJQQYU+K63K5/p8rm10yxtzorHJtqgmBmEz4qfVzVFzapquVd4tR2XKCuAySDETwfW3v/mHrYCZ'
    '28PW19cI5ByFIUX4WDukGUned4IJK+P95K0ZX2uKDXC4We0rX7JEr025MJKUu3U8SgLK5Bmln1DVc2yMKeTUfW7nBLLGoAzO'
    'sd0NPaL+CyQu6s06oVFlKKvf1e05khhnWV4v7/ONJtjK0EFIgHIYcl7wYxmL/Hd/JoKqcpizHksYVUlZGGmpdiOT4eCb3jmm'
    'FiY3O+yYW0uy8TjFNUUPNuNiTlHpNz9L/QlmhiX5mm4EDFHCkF2Qy98kcfg0TWohVjO2VH9K9BKSFzQsjDUA5mzIV2/m6/E4'
    '+wx7rzlay5t5xGlTc8yLrFKQUgQLoGEao0t0XWg9hLyBUUuh20Z9i6FuUdoWrWzBNuTuu5Hf71B5QPtOSqPmFF+jmpr3IEGL'
    'ZPwA+uLNhfaqcF4bGgqtJKuQmKFo3ZLGJMpp/ANZXUhMqB/IODQS/mwslqn6RDp8oc1RkCNbr7LINmpY2KVQicpOxaOK3Agr'
    'orSLJLZPs3+xhx1CKF4SZrprpraxvD+vPmtYH6HPGLQoFycKeTApFQQMMBC+05ptMLWICz56OXpUYabLe0f58p6AiGwIxpxq'
    'iFpsFgo/RTCvbSZXDcXaj8ZRGvxIJ6MK4SauCe6Lod5gXOaoQqHAZ73UX1qKgrGyqdG+0xHunKq+E+1HoQglJZiY0kQhkJet'
    'RBMkfENP5rRY/dXeoEOz+iso0F612SyTtFwOjLB3qeSCTyrGXXlZF5K6YrleDecpjNUKcRHJECFPF8FjWBaFjegD7PMVdBmv'
    'J+wGjYnCVBQnskNKF4I6tgWg6fzIZZQ0VL6mMwrLKZgbimuGKRFXxLcL70srFpsZ5wxvggxdGbIVxspspDRTJFGkiJyOFuuQ'
    't4MRWOzYNdfCIftaAeGrUMGL+WI0WyX/9EU3h1KHhzesz3Jxd/+7tm/RauPYEv2VPs5dV5LdCL1AgnN0ZgjICWsweAFOMtdm'
    'elrqbqOxQFoSOGE8/Pvdr3p2tSScjLNiq7urdr127dq1n0h0jIyLN6CaDdOmEwlL6YTVqf51OPwdbkDobaZGyAGzlBI1ls9T'
    'hydfo3VBJ4VdY+2/e8nXhnL8QxWDa04iZxq0o4mX8EHEDZquoyOf3XvAD6/n6LxHNmdzNr8jMmPpYG3m1u+82Mrsqlk0nTb+'
    'fwHUYevUbZfNGh1xHRXo4PEaeqZV36yrLq22J6z1ekn8MjWMnA0bSUzvH4Cjc5qxEqHmTRh7htMMp/G/HK7ukv9ReXMbdVS7'
    '37xpwOHcsM4QBk2wDYOvVMYo1tQTLYyfY2urGQ2a0xsh4XX7PY4CPjRKZlt+meEQLSnHcwx1yO27kgZPrmAr0kjUw7q0YYUq'
    'jevvyBnnK9VsqyxbQOK5x/oiFRWrYoNAKn5Ypvcr3lwJJQAeqsHHfBmivzUTl/BLzGyC7KVi7bRJcgxoreSWy8PlxxolFLhp'
    'xL4iTwe1eBW/4m+dHbYs34E9+gDImC44HecPf9t9XC13x9P73fz+a7R4AsJ831UpLd+rDGIRJjPqSp5O0nSR/cB9xgx7OkP7'
    'wRNiaOFOUuRkdHkLX+ZFoe0IJOeleH9baS/lDUwtLPBSiqHkZDLjKM1STr/S+S/z5fJ+bhJtwpacVabh5LSbVg7N78/AiamQ'
    '0pmXhVM96GzT5tWT+Q1bAVfZPOd3C/fFFE3FqW94j9ODf0e5u6/hlXx9XM4Q9+DIXmknRXhHt0ec7MuLi+toyBeb2i4cqPZF'
    'CXfR5eh4dPrL6BJDLK/BEkydeHq+tpConj/dY4zNK8ydMPotUAHDVK7Yh4+LJlfAlL87wqK8e/MFurNKcYVnUo8SMSrLSyUz'
    '4qrB/JbcwMWHy+ORSqPGQTPJM8+PhILhqtlQa7UrNGS3oijOSexAC4VvqwYYKh2CGY5ptQ5uuEYZdvfFsLtbwK7I+xsCWp0i'
    'uDyzjlctAlNA0LFy7lz/d8OVQhPwHWC7a8BinvcZZiZEc1175GugBusIULiTn5xesuEOIK+lK4z+h5/g8+j4+uJSv1DqQ/V8'
    'fHYx+m10jBnqMNxiNSS/4vnF+Y9nF8f/VgKEmbFH579QztCKpNmUtsz9NPrtPXQU3pwfvRtdvT86HlGhQBJs/Z6fk4vLE4x7'
    'yw3/eAS39/MTlbEUHUKUp4T5ZecljkJ5hwEYDi25hOFiCremHO3AOP3HbD75cvgx+vTp4ebNp0/ZG/X7LdaQ30cn0GeYdHn8'
    '9fL0eiS/a1WRgYEn+9gGHgxgvm5I4boYQx7tvAXe7NB/xOZV0Zb8O7p4+39qaF7TxLiZ72CSeS4wjotkIJ3vCNtHzySSjrTU'
    'OfpTs3b54fz69N2Ipe7J2xNoutPqE5ZilGQJy3JyifGVr0bHF7xSnZYucQw1zz+8tz/2lahRNhQGWOItAacoXAe/ToEVijDX'
    'J8sbPy/nj4sofYi6LWBHYcdkqGVS8C/Ory7Oyl3YYxUZ8Q3Rz/ksq5ukdG7mireUjmKVFngpTVdoDoNa/2Z0ToqpZU5H7GKJ'
    'IexyyQqODLlKlIo2z/kSg44ZjsdxGKljl6dsgcktqA4oXbf6XsoBTx2XOgauZK5D/1QFiV0DVBA5+uJkjGAFNRWiyGX0iKUo'
    '4a2YLibLuQnpXuFzgGZmyPAeOqU2cMRW9Yf0bgHXmmLuQaB3SiMfqQfUyusHSmmvHj7bD2j8YJ5IN+/x8uobafdNPaXT12+U'
    'lt/qMmnkE+54AY1qAa4bTl0uMURqtU2CuwYMgwvSKvALqEDlOVQ+gE+KbGi1Uswpn6EYt6yEy2dr5ztKt4x3FLYO8FaP2+Kx'
    '/KvPb+PgbgHBEt2W6Ixfx8TbSsZg4+Ckt8yv6ewLp1AApjNf4v0cMz0vc3KgQph6ltBFEm33pPfssXePGpWmnfykyHjmyFim'
    'tgsESZ+DMiJtGUN/bHdVpT16WKGZ2GF54YOLYkVGtwbranZcei6raKEjrmFLC75tbIz+b9SatzqdGFkB5mfNNGNCV9gXSgVg'
    'heIvZ7aoahkFXS1nnVjoUq/qSXUAexbJBgblgdGWR79c/0bopzmZzSMj/LCWmHFdr7FG+9Ly+EYt5g+hDME179dsQgJGS4zD'
    'C686SyqsD6bqXbr6gjVxKtfWhhL9fin/jOx6a4q5qlaa6M8y2dgeJfOmY8eaYapnT+8G6kK7Q0yhDM0w8DzCgX+epriDC5lX'
    'ZV5kTaOzJopOmrzjZPDlkckYSMXd9EHRkaKMDIZfLRPBIA2QhErDjRQ6OFfbGtE5O8KzrcMP7fLGUovqAlYbka3xon9EnqXY'
    'P4Y8RSSqtidTyIcOOS5/KEsI4nlGkwi/4CDHJUGaM0ZTLVIE5+mdR1LQzH8on9g4j9qN3kTtwFQp0xcca8C2jWddDNsM1m1a'
    'kmBqKWeoIcRUPEn6eyx9eRmK6gZItGCdewotf4gu2fyAGE+tCmfjJNJlAIdKCbCjMVu264WKSF2TL8ksSUEzwXFIH8JD0nqQ'
    'u/lX1CQhGGN1jkJjGAxXAiZ4mUvaFwnrIqKdhCcpaVQZTOB0zefIEnJFsa/wOBL+xNl2hpESDdmnlniFYmtYzNKSMHiodXFx'
    'fVheJPjKLzmFW8QFua03Uc3IeWpun7CidFZBV4/s9gafKS+QpR/jJhp2v83UJzoBq9o1HtdDGnvcLvqVw4j/HisuoprEmZmD'
    '21P0OkKrp8Bm0p3Hkcm8vNE8tbWhvDUW8m32F3HQa/eQNX4nIo6/QmpvoGEa7wueD4fhG7F1HvN8iK8qwBc8LqYUls9sBJyb'
    'nM04YklodIvW8ykpamHfYM6kye4qnxW7ReawgS9eHQSS0BKhS9qfWCEYBcNJ1kJ5f3oeR/t7lcfvpnWDXkomFG4Pv9Rx/dVA'
    'Grg3nHTltXQ1mU5r61db+/CVFpuZF4nRt2F0lhw3jtr73YE9QyrRnWXGaOBWGjOWJ4rMlAgYRcJz/HTl9XBonKVgTys/W2FK'
    'oYgVtw3KWjLl8GFsmrTcMcON2wWwG7hZ39RQPOfcOWwp8/PaleGjxol+p0OXwxcUUT+H7zV2G+UjfNNamo5XYLyDvIoCwZC9'
    'afhoAHGQKNv7cfW0at6RhmIVe2PGiNn+LYBGzC6QKIZLf5fjW0VyINaETMVR8u+omhmPqSmoarQifqIyLtJUW5AZHaIh0W5U'
    'N2OxQnzbo9Cd42cr6SBssLqWGuL0ey1RnNJ8gi6C+guiF5ABOQY5xtPQaa5KMH3jpi9d+dWqhO437lnKUJtl9cnQgG5WhrmA'
    'Un5Ndz3ZaweYFeCM6p9zIHYw19wmyR0p0HYyRzNAwEKSI/hkzGL60uVdkmZpwucH0RLvxGLQ5szSF1Dx78ZIr1+NYInnwBdM'
    'X454T2n7Y+0Xev+VeG+tT000fOSxiA0iWaTqFVp4x9HDdPIlRz4L6ov7KNs6o8QUbriIEd6n90eX1+ejS5jYd6dXV5jhgDpi'
    'WCuErK+VRMG4kbJ0QvmWPruD5mBgAIXInLIHxReOWdFuzdjtlT/u+vsXiwJnTVdKzGyLP6QVvB3omAEIKb/PFJwlh+MJQVNm'
    'PPNlVp/cNuBW1O2QR6c84wWr02ez0FuKu4Wt2bIHAe4weYp7ZFaZqgTZXyn3N60urTmg1eWbiyngdCHEaYAFzeGhbpbNrFJ1'
    'Jtq6whemTNKFXbjqw8xjrAYtWHY7o1973aHxAr20EfA9nBwcarhWs7mAB5jDoZ84Eub306dmS/5vH7LWgsxHvrXi3nMDti42'
    'EDjKGSKfyg/81KQdUm8D0wMXWnT32hOvBXcHcA+RC8ZI6cFxzubzBZr7rGPdxZXPkVfCmlTyi1pmoAVEvoyhLGegEQuWuXJK'
    'hdghSVYIbv4HZp+N0H75fP7wFq2nSSGxrjEiAXCV1L7UIuPS9hYsSKLrJVBOVFFgAMMVJunhafHShhrgYTwNT4AjXbNv9wae'
    'c8uvVWz6tTKxR0nHbT5k+VdX8IAvKoVmJHtbk6qzTDVK0rSwOKEkVjCjdpNsrqUAZUF3ec9vJQf7jmXylydAbaoXyhGXubPe'
    '8BbsRStZvVJuXSNs27D26wF2kSSZikrq1msd9MMU6Huxw8EK94JYkpSJ24sloa04f3yBmOJ5rFzwmuU4xDPvebtzScH5uJ45'
    'QaaY4TgsmaotOiZtq1XnJJ5KHMV62NP723wJbH32lpTuShR8aOKyAlJMJ7n1YnoPy2s9w0XtIV/KCxOvYjJ7XKEtXIGAmT/n'
    'hY4tnbLiDOmgynHilFGAMaSES5CeNo5mSmUbyCS0y3yXlRtkgRrJu/S/MHnuHXR7GXPn8TLBQHTqaqPzfKhDtUYs5yfWbe+r'
    'R4KhHwkWixLq1tVFDy5G9CMQdWfTNfgDAit9MM/w2ZKTTtU6yXyqU5YvaQBrevd4RxS/PLkszvmwYhFqOkNu/mmHdYI6JpYK'
    'RcQnVhxhKzHF2kemZfU4Xj1MH1DghDCIjEVs37lJWBTiB2xWrZIx4EaINH+HMnaDhoGAuxRTv1LqIKuTboFtNA1OA/ogdBUJ'
    'ZlHR8MhW9bt74uONK44gt2RkvaGL6HgGkwGcsi3Cq/kpxcWugWo2pysSYNWJH7VfZ/lkepfO+AOiOOc1gTuAwbAAlS3nmNfn'
    'qgHyonOyWjksDNvFVYhNszujTVpgWgx+aW+qOTNot+nXPPovDKlE5wQHnEHBZZE1Q1ppS5/3N0ezoueS0UatLd3DYRBbzxrr'
    'kFjnbq8oipd3a2/YtR14uRpeYSdzpPRDJY/EnYTlQgpr0jCR+pjEUnjCltXuWrPEZ/C+5I5/ESl3hghzivqUEuNjtm8gq/0W'
    'KlQBjGdzeROF9FTeplJ+M+7xhz1zCHLskOPYGmyFWk6fTUgcaLejyNXb6DSNiet54Bxh9uGkzXR028l4ukQFyzTz5SrwKvon'
    'tetYNFpV/UYNthWCbt8AyPMu7r3aOjQrqTHLKkwLxQpUX69YwIiRZ9CtFuDU4nbj4077RhxtQ/ZRPjLiS4bWwKEe0Et+8bF9'
    'cGORttIHTdx8eVfVZFUoaQzQrTisnxaPVxOY4kOXRzyMHh4XSpxJZ+Ohx4zxJ+hT+IOPEIc4+QZfJumCzIShfp3EaGqUcSSB'
    'oLXiXy3Oty/50yGUJXcg29lQmZsChZA3UOrZMZgTIOr0K0ncsJK2KeSIlNSJphUc3DYubZQZO+0vaIhD/qCRAUkDPEpXVeC5'
    '6k6UBV/rmW0lkjTTqJOPCbND6KOWt7TTtL5Rxq3UdSqt4DaTQgJtqeYgrQph7DdK7glB62bt8aHzXz+SMZ+SEN+lk9vpPYWB'
    'RRRkvi2xuC6Rjqs9IoI4lsTJDqk0TfZE4o/CcLl9odfONg6bKpO+CcuWV9Sp55gyU6Xa++PT5McPwBKStbQzT7CxpuPpjHKF'
    '2JFKgWSi0vSBkwCT6ZKWo/16dHY2uq5hEEdLvowhMqDFuOZjgid/U7UZPiE0/wwJ6xRQ7gQXpp/lSQjWJBPwQHV/GvitPwUJ'
    '3ztWi5SsHzxUqMsMCcQyRtUb3kxU4EvAXp3WTbft91Z/8Du8sATEi4UREBPhxGMrdLhapJlYJ/cCRuJp1fpHn9LcKOm21cUm'
    '1gNE63RbcWQagI4HwAf2HBxchOdvagZS24ZkX3TyJrDfwKECHPwlagI9fBLzikAoOHgSDOHTtodl2NpVHX51OuxkoY0jLPUU'
    'A6vH1FZjqwP1Z4lAfMnEUp2rTALlFKQrxi2FO7IkFZp46k/oKOt904DGLMIXeYJWcKn4x0KrJQKnp+XieFoWbRASziqAklrK'
    '+sZeBG6fIj7bGs64bOjXP1/CprkKQne+1Vo1hdbIqCHiPeRLdqQ3ml/xxi/xeI6jPuXuQrppfuxgstMVMY7qp38rsG9nx7eY'
    'PnJmRS+BExVjjpHL3S3H5kQ2HfbR7ImKIYWZUOgqUmE2K/vGi8i9kgmjh3KP2CUfqApGY+Ihx1GtVqGWJ89qDuKI8Rw48oA+'
    'f2EfSGMJlbGhhIIIWF0dOn3lpwcK2OmR9OXnWPeZwDE3jTXafnOeXmmHVUjtGMN+Y+W1wJ2Zw3AIEvGz0jDa7tUMbd8WML6q'
    'iSyFUxC9p07nQ341dIWi4NZKHa/U7Bwsp6TAXH7mnisEqEKQ9ThhtpgKC109arVJKby4Ce9ZpigAjbBHvTdSTfXG3Wp692OX'
    'v2kvIvIDeo6jb74/0bM/CpsQ6VQ20RuVhIfCKsive9MaR5BQaUXILpDAr50E+86mx6cuwendePr5cf64ksVTa9Oo7q6e1MV8'
    'UQ9z0Bxfgb2vwiHuNabLcja0XlS/gKslhY3zDrnHezQqJe9vt8/WDvfZObr2WGMYyrKUGm3IgiWr+Wyu6YVOAq7gThaPiIAz'
    'NiRG46osQYOOgqIrPNVbHLDhNl2RjcccbySlUrCAtJ4IYkLs/yP0hI6CtntSe6eqGUnszhgly/2j3iahc506uYOrTKZMDa/w'
    'PyNgdfx9YPsecYIr+cCZfBUeqCsGO78gE+G4vfwQKYG2MtBZKfGhJC3IJD/xshmdzOX6NsXIV6hkYs4DVa8KnJqA6PrxPid2'
    'mCzqYjpSxdgyjchhVAX8pHjYAOkzPiyW87E2DCahOm4743j+dzIX4txi9xjuv96K8Q0Qpa+E5u1G4+989jHKUb5MpRZV9zUM'
    '+/53+rveqJW0ThKGAeaqqd4SktArJ8UQYYUxURFXNeMy34R26x9rOiaBxCMgenlKf/9If09qsYw21mZdDTrJ8FfNflmtCaQ9'
    'Zx/a3j3YO8UJpJRQqEZFGJ120CS2dmO1BxzR8Fvt/dH1z7VDPaRD/AvHcHacwNULvhwbn9n3H348Oz1WvBPeRODx9JoDIyKK'
    'l67x1u5+/VpNvm2HqAQyEoqc0g1HFP5KfuMyw8dhtyU7Uxu7qyuWChQrTyRl47DP4tysjRrZt1/ds9i8WSKr0VrD0ZtBW37k'
    '2Saf2v79jGy7jf03me4phUhT2Uaq3to5BJEkSc6nxEvt6V0UNChLgoVzk+jgwdqKjakEw50az00V1IduIsBWxirTcSzm9rFE'
    'r4VnpABDA0IZxc/nhZnrUCZpQmRP5hpOJK1DLpgBJDxDZuCT+TLbuLZNbY4kXy4uT386PfeXqM7gPtZk9Dj36pVOn2leealG'
    'zQdJk2xlxSx9gcmTMIjmD6pAX7gAdAzquQHClGhUkaZqrpfqZ4MC5IRh4YB1aLymHhPqwL3SOTK+FzHoqoEe3hqAqqcBOQOT'
    'axpH6xlyZ9HUVaoTS4V8GFeiQbKiHdW8q4V/ItpsHRPyoT3EOucKNC/KdN5ITsVAn70Chluev3z40t+uaU1FoyXe0OprSaqr'
    'eqNmIaRCphms1BP/IG7hKZybX3OVaXD34u1Jk020CHc4ShOd2AW5l4tXjyzPivzFcflv86Vtn4WiFts+qEnQlASGwzLAIXGt'
    'YjRcnvx6uSEQRBy15vut1lpborJ+NGhDxFp624rI7l+VafmLbYdaldY/4UN9gzkYKu0oSrZxpaNVSEK9plhCTZaK8XD5DRmK'
    'jH6DubWez38sKzV5IzYpU+mKeV95ZecnCGgvheA6RtP11/RPSGPJrl2y7XcjO9tXICLFtqdbuaa5TgapxVb+yxncqJG9NceP'
    'YpoT9al6pLRFVbik5nWOnGm6fDoxJh/kRjWsNVXYIcLJnRph6tDs5gdV9TCMRibboTAvukIjXEHWwNTbuAwvomSVVA2J0Hvm'
    'EYDZxPiXFMlXZdyQ8Iqwe9+myztU6exivMNJDtfMVTPchixL/genFBdqZWWt0GtYMRffj2AvRjKLEs8xOscsnVBSoPt59J+y'
    'e/4TLzVfmtFI5QvmDB66exydcozT9LjKs4pJEWCxbRvk2wwLd+DkmoiqzAsoo4JHHxTxChCJ9VcYcvaXLioDAusRDbqIUdKm'
    'QVhAP+DnTXckTS4N47TG1uHlNOyv2Q3hYpR2BEdrcLjJJl0y0fywWk6Sso1XhrO13vLWaqdYPd1P6usKVm0OyXrmEI3qzbL9'
    '5CrTTJ3jeq3lqrZaxfPOYoJFz0x6oQqlPmlrfbsQVB6okuLK5+mrnl+gAceGPXmZdEzrhtjWDwNo388TsWv+yzTi9aqASgFn'
    'lrpfX4vleCt6GE6xd3gsfm/KpjOOHjhWHh9arcvoXKs1HA9CoyWOtGY4Eu8QJTe+zxbzKTnLePL7j0c7/y/d+e/WzkFz5+YN'
    'x6pCIeee7xFiprZU/+bbfgtlokrNXBKd2s0k0A7ApzShMtDAJIsmXNADWGQcUrMpAn09HBVkgU0C+eXH9o3xSilDxhPPnU8W'
    'sOPasaLAOCpqxUG9vN19HbsafRz5CnU1Sv+LKMz15+o2aC1lNRoOQnFIU1aS0+bAMiW8Ip8t4XfW6Jd9I6CX6bctSzYuSeKj'
    'gB6aHMfWq7JLsDTZsTrn9k7y2FLntumds6Vlz6qs9PjcFC39UMaB5ei1B1lrtctOj4q2ihRrs2qb1mlXb/96iB7A8lOHYm61'
    'RMndME+KbIetqHU+jg2m1FzocN1VEq3Pv6DRMLsNsgk5nHjD1rxv3Usl+VrQWYr4uFXIBneRKuOqqnGsGUDZ6muR2vOWYjBi'
    'DqEgsXjH8+zJ6ASO58BS3+USEIEygytlAHCFcJOXULg64EeOYFLiSFfQ1RllAWm6eIxEC9Uw1JSiVvtmZ1udYuFuQlk4FL5w'
    'Ry2vcjsJL8IsS2H9FLyKWRBDPTs7CRarMEa1TOM6tj1Ui62f4ISbLx9YP1UbkhJQmTbehPznK0cLCz79fO+rY22qPDSQq/TV'
    '644s/AtPo5vXNQlWU3J7l6S/L+m2HTvFrJN2N7c0v0b5D4ulvWjHHBRiHR6ImbJHObihNSHgBJ7yaCMSwlY9Ch3cPa1vQX5s'
    'SK2Jtm3mkUjk3sbVNmn4vknBnBFH6Edz9OPRyVszTKdbiZ9VvSRysMImboKQzCeTx8XUM08uCQPp9vtd7iSokWtK6ztI8fgg'
    's7ZYOQjWtlI9P2jrC8V7lrJn++BZlVI9Bc2V69lvq5xc7DLbivn81ixBX3DF/bhZvpgPB/1CIR9bu/n4H/YIzB4XHWrDLx5H'
    'ltdGyY9oc/w7jUE+YCXc1uK3XF+yg5JH1/thY+QuK5iNrMQ6SUJ4TSwmJyi+96/1KiKdVrdsfal143893ivzaRWwsk76w6dY'
    '6egVyxxzOIgiW+k2NccUvou5xslAaVdzilXCDRjNmlz3Jdq5lOOA68RkA5xJuqyuqCiKFDQ1twiqm07IJoPVE0U6nT0uc8nJ'
    'BUwuD6i2UqFKZvPPSmCoY3gVNdFWf+PSz2yyspPeZfu9pGZRUi2zPUeM0oJb5OeUzJb/Qaa+YBEutChy2xLPykw3zAL2qrZJ'
    'eGUhPxrNy/ZCag3V7fMCMAIzIAC/9Po1BwCB7ZScXfxUO8Siwq/KjQhes3Qi8C1QLdhFq/jpCZSmq5eqgjrx/M7APP2JC8lc'
    '2+cL5ckYSnhi0hjCoT57ephOVhI1wFLCPczhKkSuUZbDqvqScOS6rFRNlOic9mBGBbR9qk1csiVaiEi5OEqKpRUXVwOb3wO5'
    'TWe6M7HTuFvY6jAquAO+cVa3q0O2eqPDbdO8m8Mhgpb/dYf4zCk8qR2KqXxqkpPKVORCPNrm1elP16PLd3Fknk/Pr0NkFlr4'
    'iLWR3ZPC/E8d38Y8i42tyKEtUDbTqUgtDTiZAqe3XD4uHsriWo08lgXOe2JCKCUt0x02ckHaJvIFembap2Ua/I7JhiaIW+7M'
    'yLWzQVcgbVp8c4PYkU3vh1YXT0a/nH84O9saPludDGFvETCYDRva1fXJxYdrancoVCCm6yRwUash/F+ac73RytO2yXSJM5wS'
    'pcdb+loCUTWYZZ3Xrcke47VWbd0k2eMqyTWEThjKpydACM+7UxTJvifaU27ZLvPj6fnR5b9LMYU5G8als8Uenf379enxVUcn'
    'epV48m8vUf51iKnFvh8W9D4Znb3902AuL47RP+TiVxiuALOIOHFeV6cno+OjSww/jyX2as/b+B//EJ0CQpB9+XvCmijNspWJ'
    'sWgsC0XZt5qTw7DuZAikRAiL0LYw/QonPEUtVQII4TiRsqYckBGPe7H2o9D2AV2YMBpu7BuFw2hf0pQSykTh10s7z4RjsDD6'
    '7fhMLBKqdL0mpK1pGGb8dxXSVl6653gQv0NbtRoPtrM/XINHyvwSNtPiKd7aCLO2DiTBwkskxbeqq9ooNMGXuALDT6+SBG00'
    'k+TTq8baHpo9Klxlg0mTzGnjZk3lye/Z0Km7jvgI6bXWag3k9bTZoVYvdc9fLFH+X7O2tWzV4dX10eV18vYIuDn0x6OU6Di7'
    '3Bl4MXtc3drBdDWO3mLWR0UQ57MZ2+FVcCDMk6/QrQRNmZ/k5Bd++xZvCDJoTnMRixpfxwWW60EZsnBBePQfVupWOTaEy8Wt'
    'UazKqOCUu4OVfsjX6aADzGGZVTOHJyIoM3QOU/YmWpdJZCfAsq1TsJtmyBZcMUTSVWKwEjF8DamwK8xXtJ6aGQBr0bfQVeMi'
    '+LiyRTXSpwBr9GWdFlxd230GUOxIBXcSjjWR5Oly9lSr1sMbsmmb9JFiTH152RiqN9/ot9PrF267KgLv3liqcC4gUnqoNASS'
    '9fo9nT7UlZk0uh+0YwOzEUIfpkYWHbvm2qM/Fqhzq7I7CkbmUIsnHYAxrEt4s/GCtGa5yi2Rr4X7NiY/jFZcsXv9LD/ljetP'
    'mEZOjpCkN5cz614nKm5BLii0H0RFnb5CUpBSuwje3nb869uOc3+Lo3a31ahiZCv2GcpTypctQwBYIE9d+EfUCgriSGLf7gxg'
    'AkuVgjYeZdA49pZ9OrBVbt+OWR2Wmf2F92o3LEue3j8ukgzlUaiIGm6HRNuw0HpySzRr2wP6f/egrCYylYRm3Tbb8pBsVPTm'
    'OwmU1dUvU5zOF44IqElH048SNoS6v3XEver5TR//mM6m5BmCMa04/wyHkcVfSAMUzYnNgdLY6kaOieAZiod09NbDuZswSKcr'
    'VmfXrAFD34hzn5fpJC8eZwlbVBIxL096Oy7Nu7UTQ2dM4y8byPpdYYYa2hjO6LZH/T+J/qZP63bAd0yFQqXtCNXm6dlqewX0'
    'SJU7zJZ7xmTQgGmZ0QMLelCO0F6WHZQFnQLE0svM0sf7ya0I+6tsh+NIO+hp80PRZ5dUNCVlDitwxTxGmeeo6i9R63ynVw/f'
    'nCNxZ9s1tpnGG4etRJXz1xo/HBv9Xm53HTQjfZGvke1Pgz1Tg+DYIt4wym7LFO5bxCIzsYNWyh02t3BNGE2YB/7VXCzzr9Yj'
    'hlKoVZpYzfLP6eQpeVwA4chyZf9GEd3JCURHzpeehvVOTcc6KVxGPqb3nIaxSn0F33e+drX5Aktgt3QXFYvCQy18F0PCQx1P'
    'h+wBD0lc78zHn/c0NRG4qg210XrycUGISM7BaBWnXYOVnynFmSnItKhubctmkcUNC7xxKPNLkbEdh5pR3uuzKR7yLxfg/e96'
    'TLttbXBYJpdiHKi8BTxp3ITUqZtdYHaMbVBTu8EghpL8dLJEa6dDJ2melI5Rz4uonvHiLDnwkFRpVGxQqzVAgBplrWMormMw'
    'm5A6Pt+4cG9g4XZ2pMpOARvzlqOT/CkP7U2MHEAw/d5BgVDsTITpUiZf1eMaISnKK0mNUi0ZfYFjdnU7Wk2lN5OfFy5o1IUo'
    'hShQl3OQ/Yj5YzmcR9hL36wY19azZM1QvGl2X6D3opWiHu4UmSw2d/gm3mK+t2vpJYtiJr/+Wk+/WN76rJU2xixbkjqe8SWx'
    '9kL5zH6rsZpt9NuIibRRzjJFl1wmxxfv3hEdl/Nb67Ouk1+6ydX10bUEBlekZZ3JztXojEOhqVhRh+UNyPDlQopxUbT5EbfB'
    '8/FcEY5nJmGNyB6s/oVN7JnPjL9KgBiaAh29y4TrWTnRrEj9mFz9fIQO5AgnPC5McGQ7uyurn/2eJEZ6/brTCPsn2Nkwuuia'
    'YPdCKawx4F6j2m4Nj1ax+DQ6bhMQRnMr2i9SbVwrtFzZqItjybOYIMiFB3kxB0EtClAvtZEupmKiDpj4uJyxMa1M49H700Yz'
    'Yf+7nCythzWYHMCT5RP9KpbpZzTThYcGThYAKNkxlKxvXr8W21qtYh0xXh3/fHR+PgLeRrOqXoFfRpfoPVQ7VKxrJYI7+uvS'
    'xvnp9LpqN+kQgbpTbrntWix1NAr4fhiOLqRs30rXrli+s6PrtxeX74CHtCy1jA67co9vBIzpyQALyE+kdmiQJS6V+HB5Zheo'
    'oArbOYQJzlTvNQrjz4W0Kw8RGPeFzcOoOK4b5L2omTc+GxiSEEBOl/P7UHAwlWTxJSaH2gwjcLTEzna38+6myxVFOCtlvkKz'
    'fHof/XMY9XlyUHksJvk7ygaR8ULcp2um3L4qR7ctYnq1T6iKiaYjU219M2b99eG+F5dVxasgllIF+VNx/UIxt9KdgqhyjzzM'
    'uDFJoclZTSUoXCvkqufBsnzQ3pATWqdFUGUsNliy/+fXG8GqLrJLm0TgoIL8+yVdtI+hAY0Yb+T6dOEnPFA6A3OkWcEPeP3o'
    'ul8Va7q+eQ11U42YF7J/aIUNp3uPjYmW8MaOL2Qw1vPhwhsYrDng+R2hHnW6pgKKPpJDb6MpwV2pxB+D/YTJmQqBo1FU3/Ul'
    'ih/RPa9FxyIddUcYhhzuY4mdN4Gc4SVAqu9Ap61sh4FsdABdKETDidaJhf3Inmp+yIbGraUzB9o5WitTGatIfxx+LBGpjBWg'
    '28APxem2RVKOo3XAgWPtiHE6rfjVpbLKCDxJiweKyYFh1RqBXO4v6XuJ0xQgQ3s+/Ei+xg0PxVlrEk8zNDVDHMuFMxSjZEfF'
    'nzBhBsS0Z6rWR0Kr/nXe0WY6tNU5CjSNAIq9t9fOWmxPDUlgTH+9gD4orZYWwgIgG2lEmuvzpcGgQmGG4CVj4IBBFNhbyYSN'
    'o/gs02u8qophEJJourEpto4KZYeEcmfDRilJzq3iNWlAeDyroE3mZfemUR1fRPr+l4nR3d4iRljEpKyiePEUhX23/qKZRizW'
    'Qc98FGOblKLGF9dOcnR5/DPeYOGG/NPoRDExw2/2ajzLKWi/7cBbN3qZ/bVLXzn03PCbjOtZnz2Wj5qVv9fOSEcO20pEbR85'
    '+B+sR0KWf5jeFo5AZf1XC7rrcWtXT+hYMPpjimmm4JA2hoSHNw3XcQ87FvLa86fu59HZCcaZWc3vh9+o8HPZoqexpiP9vQbL'
    'Uw2BkS7UxaIvjn7B26D8xnS/8vPf8if5BcwwS0XTpbyx7Qj1T/rWKI0mOBi1rvOlxQXAL4zSP0fjH4ofp67qf2rMr+JX6tQQ'
    'XnwMuxW4wnTRZLR6dfiq1+oXe912dnCQZul4r5ONszTr7hdF0Sryg/5g/6BT5Fk/bWWtQTct0na7350MJoOsO+7u9/eLUDOc'
    'YRnFs9DAt0+vOJ32p1eH0adXRGOa+aLT6zaluOI2pN7X9qdXMZTkLmKtb1gNMxm3k/EjXHMSHWa7uXhisPt73Wwf+tTZK7r5'
    'fjvvT9rdg1YrL3qTfehyVvT64/5Bv38wGLdaB+NBlnXSrDdI9/Ji0in6XW6SW+kkxSPxBFWN9dudcdZp7eXpfnZQ9ItJa5D2'
    'J71e2m0dDA7SvV6n6HUmk6ydTYrBXnd/L+31Op1JkfbyQSuDOXMaWyzzqoayg1aRTfYn3SzPJ5ODbK/VaeW9Xi8/6O0N2hmu'
    'zbg7ybJeDqPv92AS9qCtybiTjsftg6zvNeREgNSN5GneGeeTg85g0htP9opxv9+HEUz2xzCXWe9gMugNOu0cxpFnRTbIBt1O'
    'd9Dq7fXGrU462evZjXQ3TV2vlffzzqCXt9sH7WxvkO+1u0WatwZ77XHWb3fHxWC/1R10J4B9g0lnf7/I92HE0Fyej3vtfbex'
    'ihH1AIMH+QDWo5f1snx8kA3yg0m7k+4f7Pfa471+p5Pvd3v73c4YljLvdtI0h5vN3ngvG0/6hSBDMNmIbmMvA/zq98eDvANz'
    'MGgV40m3GLcn7b28O+l223utg6w97vYHsCBF0cuLvUkngyGPx0VedPdkaSoybRsE6LUGvb32Qavbamf9brs7OTgYdPdgDdJ2'
    'fwB97vX3YFWKgwJQutuaHHS7GWBCu5u1J5PeBDDt+Rl26PP/B2OMsO8='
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
