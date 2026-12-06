#!/usr/bin/env bash
# install.sh -- 部署 telemetrygen（logs 2/s + traces 0.2/s）
# 前置: otel-collector 已就绪
set -euo pipefail
cd "$(dirname "$0")"

NS="monitoring"

kubectl -n "$NS" get deploy otel-collector >/dev/null 2>&1 || {
    echo "[ERROR] 前置缺失: 未找到 otel-collector"
    echo "        请先执行: bash k8s/bootstrap/monitoring/collect-otel/install.sh"
    exit 1
}

echo ">> 部署 telemetrygen ..."
kubectl apply -f manifests.yaml

# 镜像经 zot 代理拉取，给 3 分钟；超时不反复重试
kubectl -n "$NS" rollout status deploy/telemetrygen-logs --timeout=180s
kubectl -n "$NS" rollout status deploy/telemetrygen-traces --timeout=180s

echo ""
echo "============================================"
echo "[OK] telemetrygen 已启动"
echo "============================================"
echo ""
echo "   日志: INFO 1.5/s (demo-order) + ERROR 0.5/s (demo-payment)"
echo "   Trace: 0.2/s (demo-order，每条 3 个 child span，span 50ms)"
echo "   去向: otel-collector -> VictoriaLogs / VictoriaTraces / OpenObserve / SigNoz"
echo ""
echo "   查看 Pod: kubectl -n $NS get pods -l app.kubernetes.io/name=telemetrygen"
