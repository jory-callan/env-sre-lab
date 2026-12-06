#!/usr/bin/env bash
# uninstall.sh -- 卸载 Envoy Gateway（含 GatewayClass / EnvoyProxy / Gateway）
# FORCE=1 跳过确认
set -euo pipefail
cd "$(dirname "$0")"

NS="envoy-gateway-system"

if [ "${FORCE:-0}" != "1" ]; then
    read -r -p "将删除网关对象、release/envoy-gateway 与 ns/$NS、infra-gateway，继续? [yes/N] " ans
    [ "$ans" = "yes" ] || { echo "已取消"; exit 1; }
fi

# 先删 Gateway 等对象，避免数据面 Deployment 残留
kubectl delete -f manifests/ --ignore-not-found
helm uninstall envoy-gateway -n "$NS" 2>/dev/null || echo ">> release 不存在，跳过"
kubectl delete ns "$NS" infra-gateway --ignore-not-found

echo "[OK] 已卸载。依赖它的 HTTPRoute 会失效，Gateway API CRD 保留。"
