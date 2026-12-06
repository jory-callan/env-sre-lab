#!/usr/bin/env bash
# uninstall.sh -- 卸载 Harbor（会删除 PVC，镜像数据一起丢失）
# FORCE=1 跳过确认
set -euo pipefail
cd "$(dirname "$0")"

NS="infra-harbor"

if [ "${FORCE:-0}" != "1" ]; then
    read -r -p "将删除 release/harbor、ns/$NS 及 PVC 中的镜像数据，继续? [yes/N] " ans
    [ "$ans" = "yes" ] || { echo "已取消"; exit 1; }
fi

helm uninstall harbor -n "$NS" 2>/dev/null || echo ">> release 不存在，跳过"
kubectl delete ns "$NS" --ignore-not-found

echo "[OK] 已卸载，镜像数据已随 PVC 删除。"
