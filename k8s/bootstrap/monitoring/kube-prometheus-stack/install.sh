#!/bin/bash
# install.sh — kube-prometheus-stack (Prometheus + Grafana + Loki + Promtail)
# 注意：与 victoria-metrics-k8s-stack 二选一，不要同时部署（指标会重复采集）
# 仅需 Prometheus CRD 时请使用 only-install-crd.sh
# 用法: bash install.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NAMESPACE="monitoring"

KPS_VERSION="69.7.4"
LOKI_VERSION="6.32.0"
PROMTAIL_VERSION="6.16.6"

# 本地 chart 优先，缺失时从官方仓库拉取
ensure_chart() {
    local file="$1" repo_name="$2" repo_url="$3" chart="$4" version="$5" fallback_url="$6"
    [ -f "$SCRIPT_DIR/$file" ] && return 0
    echo ">> 本地 chart 缺失，下载 $file"
    helm repo add "$repo_name" "$repo_url" >/dev/null 2>&1 || true
    if ! helm pull "$chart" --version "$version" -d "$SCRIPT_DIR"; then
        echo ">> helm pull 失败，改用 ghproxy 下载"
        curl -fL --retry 3 -o "$SCRIPT_DIR/$file" "$fallback_url"
    fi
}

KPS_CHART="kube-prometheus-stack-${KPS_VERSION}.tgz"
LOKI_CHART="loki-${LOKI_VERSION}.tgz"
PROMTAIL_CHART="promtail-${PROMTAIL_VERSION}.tgz"

ensure_chart "$KPS_CHART" prometheus-community https://prometheus-community.github.io/helm-charts \
    prometheus-community/kube-prometheus-stack "$KPS_VERSION" \
    "https://ghproxy.com/https://github.com/prometheus-community/helm-charts/releases/download/kube-prometheus-stack-${KPS_VERSION}/${KPS_CHART}"

ensure_chart "$LOKI_CHART" grafana https://grafana.github.io/helm-charts \
    grafana/loki "$LOKI_VERSION" \
    "https://ghproxy.com/https://github.com/grafana/helm-charts/releases/download/loki-${LOKI_VERSION}/${LOKI_CHART}"

ensure_chart "$PROMTAIL_CHART" grafana https://grafana.github.io/helm-charts \
    grafana/promtail "$PROMTAIL_VERSION" \
    "https://ghproxy.com/https://github.com/grafana/helm-charts/releases/download/promtail-${PROMTAIL_VERSION}/${PROMTAIL_CHART}"

# 创建命名空间
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -

# ── 1. kube-prometheus-stack ──────────────────────────
echo ">> 安装 kube-prometheus-stack ..."
# operator 管理的组件不加 --wait，避免异步调谐导致超时
helm upgrade --install prometheus "$SCRIPT_DIR/$KPS_CHART" \
  --namespace "$NAMESPACE" \
  --values "$SCRIPT_DIR/values-kps.yaml" \
  --timeout 10m

# ── 2. Loki ───────────────────────────────────────────
echo ">> 安装 Loki ..."
helm upgrade --install loki "$SCRIPT_DIR/$LOKI_CHART" \
  --namespace "$NAMESPACE" \
  --values "$SCRIPT_DIR/values-loki.yaml" \
  --timeout 5m --wait

# ── 3. Promtail ───────────────────────────────────────
echo ">> 安装 Promtail ..."
helm upgrade --install promtail "$SCRIPT_DIR/$PROMTAIL_CHART" \
  --namespace "$NAMESPACE" \
  --values "$SCRIPT_DIR/values-promtail.yaml" \
  --timeout 5m --wait

# ── 4. Prometheus WebUI Ingress ──────────────────────
echo ">> 创建 Prometheus WebUI Ingress ..."
kubectl apply -f "$SCRIPT_DIR/prometheus-ingress.yaml"

echo ""
echo "✅ kube-prometheus-stack 部署完成"
echo "   Grafana: https://grafana.czw-sre.internal (admin/admin)"
echo "   Prometheus: https://prometheus.czw-sre.internal"
echo "   Loki API: https://loki.czw-sre.internal"
