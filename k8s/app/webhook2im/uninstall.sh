#!/usr/bin/env bash
# uninstall.sh -- 卸载 webhook2im
# FORCE=1 跳过确认
set -euo pipefail
cd "$(dirname "$0")"

NS="app-webhook2im"

if [ "${FORCE:-0}" != "1" ]; then
    read -r -p "将删除 release/webhook2im、ns/$NS 及其中资源，继续? [yes/N] " ans
    [ "$ans" = "yes" ] || { echo "已取消"; exit 1; }
fi

helm uninstall webhook2im -n "$NS" 2>/dev/null || echo ">> release 不存在，跳过"
kubectl delete ns "$NS" --ignore-not-found

echo "[OK] 已卸载 webhook2im。"
