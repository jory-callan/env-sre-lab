#!/usr/bin/env bash
# install.sh -- 安装 Envoy Gateway 并创建 GatewayClass / EnvoyProxy / Gateway
# 前置: MetalLB 已就绪（Gateway 的 LoadBalancer Service 依赖它分配 VIP）
set -euo pipefail
cd "$(dirname "$0")"

VERSION="v1.9.3"
NS="envoy-gateway-system"
CHART="gateway-helm-${VERSION}.tgz"

# 本地 chart 优先，缺失时从官方仓库拉取
if [ ! -f "$CHART" ]; then
    echo ">> 本地 chart 缺失，下载 $CHART"
    helm repo add envoy-gateway https://gateway.envoyproxy.io/charts >/dev/null 2>&1 || true
    helm pull envoy-gateway/gateway-helm --version "$VERSION" -d .
fi

echo ">> 安装 Envoy Gateway -> ns/$NS"
helm upgrade --install envoy-gateway "./$CHART" \
    -n "$NS" --create-namespace --wait --timeout 10m

echo ">> 创建 GatewayClass / EnvoyProxy / Gateway"
kubectl apply -f manifests/

echo ">> 等待 Gateway 就绪并分配 VIP"
kubectl wait --for=condition=Programmed gateway/gw -n infra-gateway --timeout=300s
kubectl -n infra-gateway get gateway gw

echo "[OK] Gateway 已就绪"
