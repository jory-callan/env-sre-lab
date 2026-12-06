#!/bin/bash
# install.sh -- 安装 cert-manager 并创建内网 PKI (demo.internal)
# 用法: bash install.sh
# 前置条件: kubectl 连接正常、Helm 可用
set -euo pipefail
cd "$(dirname "$0")"

CERT_VERSION="v1.19.6"
CHART_FILE="./cert-manager-${CERT_VERSION}.tgz"

# 本地 chart 不存在时，从远程下载
if [ ! -f "$CHART_FILE" ]; then
    echo ">> 本地 chart 未找到，下载 cert-manager ${CERT_VERSION} ..."
    curl -fsSL "https://charts.jetstack.io/charts/cert-manager-${CERT_VERSION}.tgz" \
        -o "$CHART_FILE" --connect-timeout 30 --retry 3
fi

# 监控方案优先级: chart 原生 Servicemonitor > 手写 service-monitor.yaml
# 两者都依赖 Prometheus Operator CRD，CRD 不存在时都跳过（不影响 cert-manager 本体）
if kubectl get crd servicemonitors.monitoring.coreos.com >/dev/null 2>&1; then
    echo ">> 检测到 Prometheus Operator CRD，启用 chart 原生 ServiceMonitor"
    EXTRA_ARGS=(--set prometheus.servicemonitor.enabled=true)
else
    echo "[WARN] 未检测到 Prometheus Operator CRD，跳过 ServiceMonitor（安装 monitoring 后重跑本脚本即可）"
    EXTRA_ARGS=()
fi

echo ">> 安装 cert-manager ${CERT_VERSION} ..."
helm upgrade --install cert-manager "$CHART_FILE" \
    --namespace cert-manager --create-namespace \
    -f values.yaml \
    "${EXTRA_ARGS[@]}" \
    --wait --timeout 5m

echo ">> 应用 ResourceQuota / LimitRange"
kubectl apply -f resourcequota.yaml

echo ">> 创建 CA 链与泛域名证书"
kubectl apply -f cluster-issuer.yaml

echo ">> 等待证书就绪"
kubectl -n cert-manager wait --for=condition=Ready \
    certificate/internal-root-ca certificate/wildcard-demo-internal --timeout=120s

echo "[OK] cert-manager 安装完成"
echo ""
echo "   验证:"
echo "     kubectl -n cert-manager get pods"
echo "     kubectl get clusterissuer"
echo "     kubectl -n cert-manager get certificate"
echo "     kubectl -n cert-manager get secret wildcard-demo-internal-tls"
echo ""
echo "   监控:"
echo "     优先使用 chart 原生 ServiceMonitor（集群已装 Prometheus Operator 时本脚本自动开启）"
echo "     如需手工管理，再执行: kubectl apply -f service-monitor.yaml（同样依赖 Prometheus Operator CRD）"
