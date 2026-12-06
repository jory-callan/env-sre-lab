#!/usr/bin/env bash
# install.sh -- 安装独立 metrics-server（k3s 内置版已禁用）
# 用法: bash install.sh
# 前置: kubectl 可用, Helm 可用, k3s 配置中 disable 列表包含 metrics-server
set -euo pipefail
cd "$(dirname "$0")"

VERSION="3.14.0"
RELEASE="metrics-server"
NS="kube-system"
CHART_FILE="./metrics-server-${VERSION}.tgz"

# 本地 chart 优先，缺失时从官方仓库拉取
if [ ! -f "$CHART_FILE" ]; then
    echo ">> 本地 chart 缺失，下载 metrics-server-${VERSION}.tgz"
    helm repo add metrics-server https://kubernetes-sigs.github.io/metrics-server/ >/dev/null 2>&1 || true
    helm pull metrics-server/metrics-server --version "$VERSION" -d .
fi

# 两套 metrics-server 会抢同一个 APIService，必须确保内置版处于禁用状态
if [ -f /etc/rancher/k3s/config.yaml ]; then
    if grep -qE '^[[:space:]]*-[[:space:]]*metrics-server([[:space:]]|$)' /etc/rancher/k3s/config.yaml; then
        echo ">> k3s disable 列表已包含 metrics-server"
    else
        echo "[WARN] /etc/rancher/k3s/config.yaml 未禁用内置 metrics-server"
        echo "       请在 disable 列表加入 metrics-server 并 systemctl restart k3s"
        echo "       否则两个实现会同时注册 v1beta1.metrics.k8s.io"
    fi
fi

echo ">> 安装 metrics-server ${VERSION} -> ns/${NS}"
helm upgrade --install "$RELEASE" "$CHART_FILE" \
    --namespace "$NS" \
    -f values.yaml \
    --wait --timeout 3m

echo ">> 等待 APIService 就绪"
for i in $(seq 1 30); do
    if kubectl get apiservice v1beta1.metrics.k8s.io \
        -o jsonpath='{.status.conditions[?(@.type=="Available")].status}' 2>/dev/null | grep -q True; then
        echo ">> APIService Available"
        break
    fi
    [ "$i" -eq 30 ] && { echo "[ERR] APIService 90s 内未就绪"; exit 1; }
    sleep 3
done

echo ">> 验证 Metrics API"
kubectl top nodes
echo ""
echo "[OK] metrics-server 安装完成"
echo "   kubectl top nodes"
echo "   kubectl top pods -A"
