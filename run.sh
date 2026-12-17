#!/usr/bin/env bash
# M1091V70_RUNTIME_POLICY_AUTHORITY_V1
#
# Cross-platform public Unix entrypoint for Linux and macOS.
# Desired startup policy is resolved before the proven V5 runner snapshots
# backend intent. Execution truth remains owned by Hardware Tune / the final
# productive binary and Analytics2; this wrapper never writes execution labels.

set -Eeuo pipefail

# Only the explicit generation-bound Linux App contract enters this path.
# Unsupported, missing or stale receivers must never fall back to another channel.
if [[ "$(uname -s)" == Linux ]]; then
  for option in "$@"; do
    case "$option" in
      --stage-only|--probe-no-submit|--expect-archive-sha256|--expect-archive-sha256=*)
        exec /usr/bin/python3 -I -B -c '
from pathlib import Path
import hashlib, os, stat, sys
root = Path("/opt/coded-miner/desktop-244")
def check(value):
    if not value:
        raise SystemExit(75)
check(os.geteuid() != 0 and root.resolve(strict=True) == root)
for parent in (root, *root.parents):
    s = parent.lstat()
    check(stat.S_ISDIR(s.st_mode) and s.st_uid == 0 and not s.st_mode & 0o022)
expected = {
    "core241_build_authority.py": "653d6d3b25f3e61e7c13900ef4c6117df47b797798b009b8dd2ad48a5efc2f73",
    "core242_future_build_authority.py": "712bd205ea6d9f7fc08a7c44a30989a542f42ccd1dcf85365a4422cfa4e80d6f",
    "core242_prebuild_authority.py": "d90fdc6c3deecc9d5020e444e94581d692fb3cdd4e3d67465355a4cb2abb19d7",
    "core242_public_package.py": "58d94e78023bbd29d1064ba7986178c4b32187873cabb62187f4b8d667cadd78",
    "core244_future_build_authority.py": "ac42e1101fa2a2ea94b25145f2570e201a4b2e717bfaf020021f09b6d3a6b506",
    "core244_public_package.py": "8971e57c356a1bf57f8c9f0271ab17946561bcf58d5b85c754e1a1f1b1650bc8",
    "linux_artifact_contract.py": "244bfff1dc8d0c5a1bbf901a8cc3d76569a5b146c7dfaf070ef3e85e47216426",
    "owner.py": "e85cc4e6d848ce1e17644840739612f846604a200c59681055efa4d335982e5a",
    "readers.json": "1887bba9e5bdd108b4763042b8f93324e5cae4addc39ff1f7a30197246123fcb",
    "stage.py": "8c588b27931a90ff0cf113cc2eca123f5b0c16e0446a2d4e036492853b0d8da6"
}
check({f.name for f in root.iterdir()} == set(expected) | {"SHA256SUMS", "coded-miner-stage.socket", "coded-miner-stage@.service"})
for name, digest in expected.items():
    p = root / name
    s = p.lstat()
    check(stat.S_ISREG(s.st_mode) and not s.st_mode & 0o022 and s.st_uid == 0 and s.st_nlink == 1)
    check(hashlib.sha256(p.read_bytes()).hexdigest() == digest)
os.execv("/usr/bin/python3", ["/usr/bin/python3", "-I", "-B", str(root/"owner.py"), *sys.argv[1:]])
' "$@"
        ;;
    esac
  done
fi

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
