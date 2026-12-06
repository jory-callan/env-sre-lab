#!/usr/bin/env bash
# uninstall.sh -- 卸载 Vector（Helm release）
set -euo pipefail
cd "$(dirname "$0")"

helm uninstall vector --namespace monitoring || true

echo ">> Vector 已卸载；节点上的 /var/lib/vector 缓冲目录保留，按需手动清理："
echo "   rm -rf /var/lib/vector"
