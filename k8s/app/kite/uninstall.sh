#!/usr/bin/env bash
# uninstall.sh -- 卸载 Kite（会删除 sqlite PVC）
# FORCE=1 跳过确认
set -euo pipefail
cd "$(dirname "$0")"

NS="app-kite"

if [ "${FORCE:-0}" != "1" ]; then
    read -r -p "将删除 release/kite、ns/$NS 及 sqlite 数据，继续? [yes/N] " ans
    [ "$ans" = "yes" ] || { echo "已取消"; exit 1; }
fi

helm uninstall kite -n "$NS" 2>/dev/null || echo ">> release 不存在，跳过"
kubectl delete ns "$NS" --ignore-not-found

echo "[OK] 已卸载，Kite 的用户与配置数据已随 PVC 删除。"
