#!/usr/bin/env bash
# uninstall.sh -- 卸载 MetalLB（CRD 保留）
# FORCE=1 跳过确认
set -euo pipefail
cd "$(dirname "$0")"

NS="metallb-system"

if [ "${FORCE:-0}" != "1" ]; then
    read -r -p "将删除 release/metallb 与 ns/$NS，继续? [yes/N] " ans
    [ "$ans" = "yes" ] || { echo "已取消"; exit 1; }
fi

helm uninstall metallb -n "$NS" 2>/dev/null || echo ">> release 不存在，跳过"
kubectl delete ns "$NS" --ignore-not-found

echo "[OK] 已卸载。CRD 保留，如需彻底清除："
echo "     kubectl get crd | grep metallb.io | awk '{print \$1}' | xargs kubectl delete crd"
