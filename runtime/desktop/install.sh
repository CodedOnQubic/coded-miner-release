#!/bin/bash
# Admin installation on a clean host only. The protected directory is never overwritten.
set -euo pipefail
export PATH=/usr/bin:/bin
[[ "$(id -u)" == 0 && "$(uname -sm)" == 'Linux x86_64' && "$#" == 2 && "$2" =~ ^[0-9a-f]{64}$ ]] || exit 64
getent group coded-miner >/dev/null
test -x /usr/bin/python3
test -x /usr/bin/curl
test -d /run/systemd/system
dest=/opt/coded-miner/desktop-244
for p in "$dest" /etc/systemd/system/coded-miner-stage{.socket,@.service}; do
  [[ ! -e "$p" && ! -L "$p" ]] || exit 73
done
# Copy to a private root directory prior to checking. Do not execute caller files.
if [[ ! -e /opt/coded-miner ]]; then mkdir -m 0755 /opt/coded-miner; fi
for dir in /opt /opt/coded-miner; do
  [[ -d "$dir" && ! -L "$dir" && "$(stat -c %u "$dir")" = 0 ]] || exit 73
  (( (8#$(stat -c %a "$dir") & 0022) == 0 )) || exit 73
done
tmp="$(mktemp -d /opt/coded-miner/.desktop-244.XXXXXXXX)"
for file in owner.py stage.py core{242,244}_public_package.py core{241_build,242_prebuild,242_future_build,244_future_build}_authority.py linux_artifact_contract.py coded-miner-stage{.socket,@.service} readers.json SHA256SUMS; do
  install -m 0444 -o root -g root -- "$1/$file" "$tmp/$file"
done
cd "$tmp"
printf '%s  SHA256SUMS\n' "$2" | sha256sum --strict -c -
sha256sum --strict -c SHA256SUMS
chmod 0755 "$tmp"
mv -T -- "$tmp" "$dest"
for unit in coded-miner-stage.socket coded-miner-stage@.service; do
  ln -s "$dest/$unit" "/etc/systemd/system/$unit"
done
systemctl daemon-reload
systemctl enable --now coded-miner-stage.socket
