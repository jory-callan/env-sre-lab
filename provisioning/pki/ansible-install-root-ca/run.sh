#!/usr/bin/env bash
# 在任意目录执行本脚本均可，自动使用脚本所在目录的 inventory 与 playbook。
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CERT="$DIR/../root-ca.crt"
[[ -f "$CERT" ]] || { echo "缺少根证书: $CERT" >&2; exit 1; }
cd "$DIR"
exec ansible-playbook install-root-ca.yml "$@"
