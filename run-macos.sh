#!/bin/bash
# CODED_MACOS_VANILLA_BOOTSTRAP_V1306: system shell/curl/plutil/tar only until
# the digest-verified package supplies its own Python. No Homebrew/Xcode/install.
set -Eeuo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PYTHONDONTWRITEBYTECODE=1
unset PYTHONHOME PYTHONUSERBASE PYTHONPATH
[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || { echo 'ERROR: Apple Silicon macOS required' >&2; exit 65; }
channel=latest
case "${CODED_BETA_REQUESTED:-${CODED_BETA:-${BETA:-}}}" in 1|yes|true|beta) channel=beta ;; esac
backend=mac
selected=""
threads=0
wallet="${WALLET:-${QUBIC_WALLET:-}}"
worker="${WORKER:-${QUBIC_WORKER:-}}"
pool="${POOL:-pool.codedonqubic.com:7777}"
choose_backend() {
  [[ -z "$selected" || "$selected" == "$1" ]] || { echo 'ERROR: conflicting CPU/GPU/backend flags' >&2; exit 64; }
  selected="$1"; backend="$1"
}
while (($#)); do
  case "$1" in
    -beta|--beta) channel=beta ;;
    -latest|--latest) channel=latest ;;
    -gpu|--gpu|-gpu_only|--gpu-only)
      echo 'ERROR: retired GPU arguments; Mac selects CPU/GPU automatically' >&2; exit 64 ;;
    -auto|--auto) choose_backend mac ;;
    --backend=*) value="${1#*=}"; [[ "$value" != auto ]] || value=mac; choose_backend "$value" ;;
    --backend) shift; (($#)) || exit 64; value="$1"; [[ "$value" != auto ]] || value=mac; choose_backend "$value" ;;
    --wallet|--worker|--pool|--threads)
      option="$1"; shift; (($#)) || exit 64
      case "$option" in --wallet) wallet="$1";; --worker) worker="$1";; --pool) pool="$1";; --threads) threads="$1";; esac ;;
    -[0-9]*) threads="${1#-}" ;;
    --help|-h)
      echo 'CODED Mac: WALLET=... WORKER=... bash run.sh --beta [--backend=neon] [--threads N]'
      echo 'Mac selects the packaged CPU/GPU runtime locally. Threads default to auto. Apple Silicon, macOS 12+.'; exit 0 ;;
    *) echo "ERROR: unsupported Mac argument: $1" >&2; exit 64 ;;
  esac
  shift
done
# Public starts expose automatic Mac selection and explicit CPU-only NEON.
# An already running supervisor may retain its
# native lane across an update; the new package validates the stop/hash receipt
# before it can execute. Environment presence alone never authorizes execution.
[[ "$backend" == mac || "$backend" == neon || ( -n "${CODED_MACOS_SAME_LAYOUT_RESUME:-}" && "$backend" =~ ^(metal|hybrid)$ ) ]] || exit 64
[[ "$threads" =~ ^[0-9]+$ && "$threads" -le 1024 ]] || exit 64
[[ "$wallet" =~ ^[A-Z]{60}$ && "$worker" =~ ^[A-Za-z0-9_.-]{1,80}$ ]] || { echo 'ERROR: set a valid WALLET and WORKER' >&2; exit 64; }
channel_url="${CODED_MAC_CHANNEL_URL:-https://api.codedonqubic.com/admin/release/channel-status}"
release_api="${CODED_MAC_RELEASE_API:-https://api.github.com/repos/CodedOnQubic/coded-miner-release/releases/tags}"
download_base="${CODED_MAC_DOWNLOAD_BASE:-https://github.com/CodedOnQubic/coded-miner-release/releases/download}"
for url in "$channel_url" "$release_api" "$download_base"; do
  case "$url" in
    https://*) ;;
    http://127.0.0.1:*|http://localhost:*) [[ "${CODED_ALLOW_FEATURE_VALIDATION:-0}" == 1 ]] || exit 64 ;;
    *) echo 'ERROR: untrusted download transport' >&2; exit 64 ;;
  esac
done
umask 077
cache_parent="${CODED_MAC_PACKAGE_CACHE:-$HOME/.coded-miner/packages/macos}"
mkdir -p "$cache_parent"
stage="$(mktemp -d "$cache_parent/.stage.XXXXXX")"
curl -fsSL --connect-timeout 5 --max-time 20 "$channel_url" -o "$stage/channel.json"
latest_prefix=public_latest
case "$(plutil -type macos_latest "$stage/channel.json" 2>/dev/null || true)" in
  dictionary) latest_prefix=macos_latest ;;
  ''|'(any)') ;;
  *) echo 'ERROR: invalid macOS Latest offer' >&2; exit 69 ;;
esac
promoted=0
if [[ "$channel" == beta ]]; then
  disabled="$(plutil -extract beta_disabled.disabled raw -o - "$stage/channel.json" 2>/dev/null || true)"
  disabled_commit="$(plutil -extract beta_disabled.commit raw -o - "$stage/channel.json" 2>/dev/null || true)"
  if [[ "$disabled" == true ]]; then
    latest_commit="$(plutil -extract "$latest_prefix.commit" raw -o - "$stage/channel.json" 2>/dev/null || true)"
    if [[ "$disabled_commit" =~ ^[0-9a-f]{40}$ && "$latest_commit" == "$disabled_commit" ]]; then
      promoted=1
      channel=latest
    else
      echo 'ERROR: disabled Beta has no identical promoted Latest; refusing fallback' >&2; exit 69
    fi
  fi
fi
if [[ "$channel" == beta ]]; then prefix=beta; else prefix="$latest_prefix"; fi
alias=coded-miner-macos-arm64-beta-latest.tar.gz
if [[ "$prefix" == public_latest ]]; then alias=coded-miner-macos-arm64-latest.tar.gz; fi
version="$(plutil -extract "$prefix.version" raw -o - "$stage/channel.json")"
commit="$(plutil -extract "$prefix.commit" raw -o - "$stage/channel.json")"
status="$(plutil -extract "$prefix.status" raw -o - "$stage/channel.json" 2>/dev/null || true)"
release_stage="$(plutil -extract "$prefix.stage" raw -o - "$stage/channel.json" 2>/dev/null || true)"
for readiness in "$status" "$release_stage"; do
  case "$readiness" in ''|completed|complete|ok|ready|published|active) ;;
    *) echo 'ERROR: Mac channel is not ready; refusing partial release' >&2; exit 69 ;;
  esac
done
if [[ "$channel" == beta ]]; then
  disabled="$(plutil -extract beta_disabled.disabled raw -o - "$stage/channel.json" 2>/dev/null || true)"
  disabled_commit="$(plutil -extract beta_disabled.commit raw -o - "$stage/channel.json" 2>/dev/null || true)"
  if [[ "$disabled" == true && ( -z "$disabled_commit" || "$disabled_commit" == "$commit" ) ]]; then
    echo 'ERROR: selected Beta is disabled; refusing channel fallback' >&2; exit 69
  fi
fi
mac_ready="$(plutil -extract "$prefix.assets.macos.ok" raw -o - "$stage/channel.json" 2>/dev/null || true)"
[[ "$version" =~ ^[A-Za-z0-9_.+-]+$ && "$commit" =~ ^[0-9a-f]{40}$ && "$mac_ready" == true ]] || {
  echo "ERROR: no qualified native Mac package on $channel; refusing legacy/channel fallback" >&2; exit 69;
}
[[ "$version" == *"$commit"* ]] || { echo 'ERROR: source/version identity mismatch' >&2; exit 69; }
cache="$cache_parent/$version"
archive_sha=""
archive_size=""
core_profile="$(plutil -extract "$prefix.core_profile" raw -o - "$stage/channel.json" 2>/dev/null || true)"
if [[ "$promoted" == 1 && "$core_profile" == 245 ]]; then
  # A Linux-only switch or stale withdrawal cannot move the Mac channel.
  [[ "$prefix" == macos_latest \
      && "$(plutil -type beta "$stage/channel.json")" == '(any)' \
      && "$(plutil -type beta_disabled.disabled "$stage/channel.json")" == bool \
      && "$(plutil -extract beta_disabled.reason raw -o - "$stage/channel.json")" == native2_global_beta_promoted_to_latest \
      && "$(plutil -extract beta_disabled.beta_version raw -o - "$stage/channel.json")" == "$version" \
      && "$(plutil -extract beta_disabled.public_version raw -o - "$stage/channel.json")" == "$version" ]] || {
    echo 'ERROR: no matching global Mac promotion' >&2; exit 69;
  }
fi
if [[ "$prefix" == macos_latest || "$core_profile" =~ ^(243|244|245)$ ]]; then
  [[ "$(plutil -type "$prefix.core_profile" "$stage/channel.json")" == integer ]] || {
    echo 'ERROR: invalid macOS core profile' >&2; exit 69;
  }
  offer_channel="$(plutil -extract "$prefix.channel" raw -o - "$stage/channel.json")"
  asset_prefix="$prefix.assets.macos"
  archive_sha="$(plutil -extract "$asset_prefix.sha256" raw -o - "$stage/channel.json")"
  archive_size="$(plutil -extract "$asset_prefix.size" raw -o - "$stage/channel.json")"
  [[ "$core_profile" =~ ^(243|244|245)$ && "$offer_channel" == "$channel" \
      && "$(plutil -extract "$asset_prefix.status" raw -o - "$stage/channel.json")" == published \
      && "$(plutil -extract "$asset_prefix.name" raw -o - "$stage/channel.json")" == "$alias" \
      && "$(plutil -extract "$asset_prefix.commit" raw -o - "$stage/channel.json")" == "$commit" \
      && "$(plutil -extract "$asset_prefix.version" raw -o - "$stage/channel.json")" == "$version" \
      && "$archive_sha" =~ ^[0-9a-f]{64}$ && "$archive_sha" =~ [1-9a-f] \
      && "$archive_size" =~ ^[1-9][0-9]{0,8}$ ]] || {
    echo 'ERROR: invalid macOS archive binding' >&2; exit 69;
  }
  cache="$cache_parent/$archive_sha"
fi
if [[ -n "${CODED_MAC_EXPECTED_UPDATE:-}" ]]; then
  [[ "$core_profile" == 245 && "$CODED_MAC_EXPECTED_UPDATE" == "$channel|$commit|$archive_sha" ]] || {
    echo 'ERROR: Mac offer changed after staging' >&2; exit 69;
  }
  unset CODED_MAC_EXPECTED_UPDATE
fi
check_package() {
  local directory="$1"
  [[ -x "$directory/coded-miner/python/bin/python3" && -f "$directory/coded-miner/coded-package-check.py" ]] || return 1
  "$directory/coded-miner/python/bin/python3" -I -B "$directory/coded-miner/coded-package-check.py" "$directory/coded-miner" "$commit" "$version" >/dev/null
}
if [[ ! -d "$cache" ]]; then
  curl -fsSL --connect-timeout 5 --max-time 30 "$release_api/$version" -o "$stage/release.json"
  index=0; expected=""; artifact_url=""
  while [[ "$index" -lt 100 ]]; do
    name="$(plutil -extract "assets.$index.name" raw -o - "$stage/release.json" 2>/dev/null || true)"
    [[ -n "$name" ]] || break
    if [[ "$name" == "$alias" ]]; then
      expected="$(plutil -extract "assets.$index.digest" raw -o - "$stage/release.json")"
      artifact_url="$(plutil -extract "assets.$index.browser_download_url" raw -o - "$stage/release.json")"
      break
    fi
    index=$((index+1))
  done
  [[ "$expected" =~ ^sha256:[0-9a-f]{64}$ && "$artifact_url" == "$download_base/$version/$alias" ]] || {
    echo 'ERROR: exact versioned Mac asset/digest not found' >&2; exit 69;
  }
  [[ -z "$archive_sha" || "$expected" == "sha256:$archive_sha" ]] || {
    echo 'ERROR: Mac channel and release archive SHA256 differ' >&2; exit 69;
  }
  curl -fsSL --connect-timeout 5 --max-time 300 "$artifact_url" -o "$stage/package.tar.gz"
  [[ -z "$archive_size" || "$(stat -f %z "$stage/package.tar.gz")" == "$archive_size" ]] || {
    echo 'ERROR: Mac archive size differs from the channel offer' >&2; exit 69;
  }
  actual="$(shasum -a 256 "$stage/package.tar.gz" | awk '{print $1}')"
  [[ "$actual" == "${expected#sha256:}" ]] || { echo 'ERROR: archive SHA256 mismatch' >&2; exit 69; }
  # The complete archive digest was verified before any extraction or execution.
  tar -tzf "$stage/package.tar.gz" | awk 'BEGIN {bad=0} /^\// || /(^|\/)\.\.($|\/)/ {bad=1} END {exit bad}'
  tar -xzf "$stage/package.tar.gz" -C "$stage"
  check_package "$stage" || { echo 'ERROR: incomplete/unqualified native package' >&2; exit 69; }
  # Atomic installation without overwriting any prior package or nesting one
  # staging tree inside a concurrently installed cache directory.
  "$stage/coded-miner/python/bin/python3" -I -B -c 'import os,sys
try: os.rename(sys.argv[1],sys.argv[2])
except OSError:
    if not os.path.isdir(sys.argv[2]): raise' "$stage" "$cache"
fi
check_package "$cache" || { echo 'ERROR: cached package failed integrity check; preserved for inspection' >&2; exit 69; }
# The existing foreground-parent update handoff is retained. A background
# check stages/verifies only; it never starts, stops or signals a miner.
if [[ "${CODED_MAC_STAGE_ONLY:-0}" == 1 ]]; then
  echo "MACOS_STAGE_READY source=$commit"
  if [[ -n "$archive_sha" ]]; then
    echo "MACOS_STAGE_OFFER channel=$channel archive_sha256=$archive_sha"
  fi
  exit 0
fi
export CODED_MACOS_ONELINER_SOURCE="$commit"
export CODED_MACOS_ONELINER_CHANNEL="$channel"
export CODED_MACOS_ONELINER_ARCHIVE_SHA256="$archive_sha"
export CODED_POOL_API_BASE="https://api.codedonqubic.com"
export CODED_POOL_API_URL="$CODED_POOL_API_BASE"
export CODED_RIG_ID="$worker"
export CODED_MACOS_BOOTSTRAP_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/$(basename "${BASH_SOURCE[0]}")"
exec /bin/bash "$cache/coded-miner/coded-miner-macos" --pool "$pool" --wallet "$wallet" --worker "$worker" --backend "$backend" --threads "$threads"
