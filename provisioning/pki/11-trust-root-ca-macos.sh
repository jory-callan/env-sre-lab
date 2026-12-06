#!/usr/bin/env bash
# 把共用根 CA 加入 macOS 系统钥匙串。需要 sudo。
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CERT="$DIR/root-ca.crt"
[[ -f "$CERT" ]] || { echo "缺少 $CERT" >&2; exit 1; }

sudo security add-trusted-cert \
  -d -r trustRoot \
  -k /Library/Keychains/System.keychain \
  "$CERT"
echo "已加入 macOS System keychain"
