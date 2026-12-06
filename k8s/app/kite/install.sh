#!/usr/bin/env bash
# install.sh -- 安装 Kite（开源 Kubernetes 多集群控制台）
set -euo pipefail
cd "$(dirname "$0")"

VERSION="0.17.0"
NS="app-kite"
CHART="kite-${VERSION}.tgz"

# 本地 chart 优先，缺失时从 GHCR 拉取（OCI）
if [ ! -f "$CHART" ]; then
    echo ">> 本地 chart 缺失，拉取 oci://ghcr.io/kite-org/charts/kite:$VERSION"
    helm pull oci://ghcr.io/kite-org/charts/kite --version "$VERSION" -d .
fi

echo ">> 安装 Kite -> ns/$NS"
helm upgrade --install kite "./$CHART" \
    -n "$NS" --create-namespace -f values.yaml --wait --timeout 10m

# chart 生成的 HTTPRoute 无法指定 listener，这里限定只挂 https，
# 让 80 端口只保留下面的 301 跳转，避免同 host 路由重叠
kubectl -n "$NS" patch httproute kite --type=json \
    -p '[{"op":"add","path":"/spec/parentRefs/0/sectionName","value":"https"}]'

echo ">> 创建 HTTP -> HTTPS 跳转"
kubectl apply -f manifests/

echo "[OK] 入口: https://kite.demo.internal（依赖 Envoy Gateway）"
