#!/bin/bash
# install.sh — VictoriaMetrics K8s Stack（指标 + 日志，单 Chart）
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NAMESPACE="monitoring"
VERSION="0.98.1"
CHART_FILE="$SCRIPT_DIR/victoria-metrics-k8s-stack-${VERSION}.tgz"

# 本地 chart 优先，缺失时从官方仓库拉取
if [ ! -f "$CHART_FILE" ]; then
  echo ">> 本地 chart 缺失，下载 victoria-metrics-k8s-stack-${VERSION}.tgz"
  helm repo add vm https://victoriametrics.github.io/helm-charts >/dev/null 2>&1 || true
  if ! helm pull vm/victoria-metrics-k8s-stack --version "$VERSION" -d "$SCRIPT_DIR"; then
    echo ">> helm pull 失败，改用 ghproxy 下载"
    curl -fL --retry 3 -o "$CHART_FILE" \
      "https://ghproxy.com/https://github.com/VictoriaMetrics/helm-charts/releases/download/victoria-metrics-k8s-stack-${VERSION}/victoria-metrics-k8s-stack-${VERSION}.tgz"
  fi
fi

# 前置: Gateway 必须已就绪（HTTPRoute 的 parentRefs 指向 infra-gateway/gw）
kubectl -n infra-gateway get gateway gw >/dev/null 2>&1 || {
  echo "❌ 前置缺失: 未找到 Gateway infra-gateway/gw"
  echo "   请先执行: bash k8s/bootstrap/envoy-gateway/install.sh"
  exit 1
}

kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -

# 前置: Prometheus Operator CRD（ServiceMonitor/PodMonitor 兼容）
# 复用同级 kube-prometheus-stack 的 only-install-crd.sh，仅装 CRD，不部署 Prometheus 栈
# @option 集群已由 kube-prometheus-stack 提供 CRD 时，可注释掉下一行跳过
bash "$SCRIPT_DIR/../kube-prometheus-stack/only-install-crd.sh"

echo ">>> 安装 victoria-metrics-k8s-stack（指标 + 日志）..."
# operator 管理的组件不加 --wait，避免异步调谐导致超时
helm upgrade --install vm "$CHART_FILE" \
  --namespace "$NAMESPACE" \
  --values "$SCRIPT_DIR/values-vmstack.yaml" \
  --timeout 10m

# ── 离线 Dashboard 导入 ─────────────────────────────────
# dashboard/**/*.json 打成 ConfigMap（grafana_dashboard=1），由 Grafana sidecar 自动加载。
# 可单独执行: bash dashboard/install-dashboards.sh [命名空间]
if [ -d "$SCRIPT_DIR/dashboard" ]; then
  bash "$SCRIPT_DIR/dashboard/install-dashboards.sh" "$NAMESPACE"
fi

echo ""
echo "============================================"
echo "✅ VictoriaMetrics K8s Stack 部署完成"
echo "============================================"
echo ""
echo "   访问地址（网关 infra-gateway/gw）:"
echo "   Grafana:  https://grafana.demo.internal  (admin / admin123)"
echo "   Metrics:  https://metrics.demo.internal"
echo "   Logs:     https://logs.demo.internal"
echo "   Traces:   https://traces.demo.internal"
echo ""
echo "   Grafana 内置 5 个数据源（自动配置）:"
echo "   - VictoriaMetrics           — PromQL 兼容查询"
echo "   - VictoriaMetrics (Native)  — MetricsQL 原生查询"
echo "   - VictoriaLogs              — LogsQL 日志查询"
echo "   - Alertmanager              — 告警状态查询"
echo "   - VictoriaTraces            — Jaeger 兼容 trace 查询"
echo ""
echo "   已启用存储: VMSingle(8428) / VLSingle(9428) / VTSingle(10428)，均 7d 保留、PVC 10Gi"
echo "   VictoriaTraces 查询: https://traces.demo.internal/select/jaeger/api/services"
echo ""
echo "   查看 Pod:  kubectl -n $NAMESPACE get pods -l 'app.kubernetes.io/instance=vm'"
