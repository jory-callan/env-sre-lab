#!/usr/bin/env bash
# uninstall.sh -- 卸载 OpenTelemetry Collector
set -euo pipefail

NS="monitoring"

echo ">> 删除 Gateway API 路由 ..."
kubectl delete -f gateway-routes.yaml --ignore-not-found 2>/dev/null || true

echo ">> 卸载 OpenTelemetry Collector ..."
helm uninstall otel-collector -n "$NS" --ignore-not-found --wait

echo ""
echo "[OK] 卸载完成（Deployment 无 PVC，无需清理存储）"
