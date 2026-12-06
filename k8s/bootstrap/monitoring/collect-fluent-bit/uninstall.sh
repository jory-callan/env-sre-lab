#!/usr/bin/env bash
# uninstall.sh -- 卸载 Fluent Bit
set -euo pipefail

NS="monitoring"

echo ">> 卸载 Fluent Bit ..."
helm uninstall fluent-bit -n "$NS" --ignore-not-found --wait

echo ""
echo "[OK] 卸载完成（DaemonSet 无 PVC，无需清理存储）"
