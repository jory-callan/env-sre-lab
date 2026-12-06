#!/usr/bin/env bash
# 把共用根 CA 加入 Linux 系统信任库。需要 sudo。
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CERT="$DIR/root-ca.crt"
[[ -f "$CERT" ]] || { echo "缺少 $CERT" >&2; exit 1; }

if command -v update-ca-certificates >/dev/null 2>&1; then
  sudo install -m 0644 "$CERT" /usr/local/share/ca-certificates/pve-minipc-root-ca.crt
  sudo update-ca-certificates
  echo "已加入 Debian/Ubuntu 信任库"
  exit 0
fi

if command -v update-ca-trust >/dev/null 2>&1; then
  sudo install -m 0644 "$CERT" /etc/pki/ca-trust/source/anchors/pve-minipc-root-ca.crt
  sudo update-ca-trust
  echo "已加入 RHEL/Fedora 信任库"
  exit 0
fi

echo "未识别的发行版：找不到 update-ca-certificates 或 update-ca-trust" >&2
exit 1
