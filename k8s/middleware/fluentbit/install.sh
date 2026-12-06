#!/bin/bash
# install.sh — Fluent Bit 日志采集（VictoriaLogs 后端）
# Usage: bash install.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NAMESPACE="fluentbit"
CHART_FILE="$SCRIPT_DIR/helm-chart-fluent-bit-0.57.9.tgz"
VALUES="$SCRIPT_DIR/values.yaml"

echo ">> 创建 namespace ..."
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -

echo ">> 安装 Fluent Bit (chart: helm-chart-fluent-bit-0.57.9.tgz) ..."
helm upgrade --install fluent-bit "$CHART_FILE" \
  --namespace "$NAMESPACE" \
  --values "$VALUES" \
  --timeout 5m --wait

echo ""
echo "✅ Fluent Bit 部署完成"
echo "   命名空间: $NAMESPACE"
echo "   后端: VictoriaLogs (vlsingle-monitoring.monitoring.svc.cluster.local:9428)"
echo "   查看: kubectl -n $NAMESPACE get pods"
echo "   日志: kubectl -n $NAMESPACE logs -l app.kubernetes.io/name=fluent-bit"
echo ""
echo "   如需验证日志写入:"
echo "     curl -s 'http://vm-logs.demo.internal/select/0/victorialogs/api/v1/query_range?query=count(*)'"
echo "   或 Grafana → VictoriaLogs datasource → LogsQL: * | count()"
echo ""
echo "   # @option 采集粒度控制:"
echo "   # - 按 namespace: 编辑 filters 中 grep 配置"
echo "   # - 按日志级别: 编辑 filters 中 grep 配置"
echo "   # - 排除 Pod: 在 Pod 上添加 annotation fluentbit.io/exclude: \"true\""
