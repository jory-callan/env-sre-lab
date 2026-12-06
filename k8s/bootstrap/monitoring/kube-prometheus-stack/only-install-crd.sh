#!/bin/bash
# only-install-crd.sh — 仅安装 Prometheus Operator CRD（不部署 Prometheus 栈）
# 用途：给 VictoriaMetrics Operator 等组件提供 ServiceMonitor / PodMonitor /
#       PrometheusRule / Probe CRD，使其可以继续使用 Prometheus 生态的声明方式。
# 来源：复用本目录 kube-prometheus-stack-<version>.tgz 内置的 charts/crds
#       （chart 69.7.4 / prometheus-operator v0.80.1），不产生 Helm release。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VERSION="69.7.4"
CHART_FILE="$SCRIPT_DIR/kube-prometheus-stack-${VERSION}.tgz"
NAMESPACE="monitoring"   # VictoriaMetrics Operator 所在命名空间

# 本地 chart 优先，缺失时从官方仓库拉取
if [ ! -f "$CHART_FILE" ]; then
  echo ">> 本地 chart 缺失，下载 kube-prometheus-stack-${VERSION}.tgz"
  helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null 2>&1 || true
  if ! helm pull prometheus-community/kube-prometheus-stack --version "$VERSION" -d "$SCRIPT_DIR"; then
    echo ">> helm pull 失败，改用 ghproxy 下载"
    curl -fL --retry 3 -o "$CHART_FILE" \
      "https://ghproxy.com/https://github.com/prometheus-community/helm-charts/releases/download/kube-prometheus-stack-${VERSION}/kube-prometheus-stack-${VERSION}.tgz"
  fi
fi

# 是否由本次新增。仅在“之前没有 CRD”时，才需要通知调用方重启 operator
NEW_CRDS=false
if ! kubectl get crd servicemonitors.monitoring.coreos.com >/dev/null 2>&1; then
  NEW_CRDS=true
fi

# 默认幂等：CRD 已存在就跳过，避免用较旧的内置 CRD 覆盖集群里更新的版本
if [ "$NEW_CRDS" = "false" ] && [ "${FORCE:-false}" != "true" ]; then
  echo ">>> Prometheus Operator CRD 已存在，跳过安装"
  echo "    如需强制刷新，执行: FORCE=true bash $0"
  exit 0
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo ">>> 从 kube-prometheus-stack-${VERSION}.tgz 提取 CRD ..."
tar -xzf "$CHART_FILE" -C "$TMP_DIR" kube-prometheus-stack/charts/crds/crds
CRD_DIR="$TMP_DIR/kube-prometheus-stack/charts/crds/crds"

# server-side apply：CRD 体积较大，且能安全合并已存在的字段
echo ">>> 安装 Prometheus Operator CRD（server-side apply）..."
kubectl apply --server-side --force-conflicts -f "$CRD_DIR"

echo ""
echo "✅ Prometheus Operator CRD 安装完成"
kubectl get crd \
  servicemonitors.monitoring.coreos.com \
  podmonitors.monitoring.coreos.com \
  prometheusrules.monitoring.coreos.com \
  -o name

# @option 需要联网时，也可改用官方 CRD-only chart（仅 CRD，无工作负载）：
# helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
# helm upgrade --install prometheus-operator-crds prometheus-community/prometheus-operator-crds \
#   -n "$NAMESPACE" --version 33.0.2

# 先装监控栈、后补 CRD 的场景：operator 进程启动时还没有这些 CRD，必须重启才会加载
# Prometheus CRD 的 informer/webhook（否则 ServiceMonitor 不会被转换）
if [ "$NEW_CRDS" = "true" ] && kubectl -n "$NAMESPACE" get deploy vm-victoria-metrics-operator >/dev/null 2>&1; then
  echo ">>> 检测到 CRD 为本次新增，重启 VictoriaMetrics Operator 以加载转换器 ..."
  kubectl -n "$NAMESPACE" rollout restart deploy/vm-victoria-metrics-operator
  kubectl -n "$NAMESPACE" rollout status deploy/vm-victoria-metrics-operator --timeout=120s
fi
