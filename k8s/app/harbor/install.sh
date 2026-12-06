#!/usr/bin/env bash
# install.sh -- 安装 Harbor（NodePort 30082，内置 DB/Redis，关闭 trivy）
set -euo pipefail
cd "$(dirname "$0")"

VERSION="1.19.4"
NS="infra-harbor"
CHART="harbor-${VERSION}.tgz"
ADMIN_PASSWORD="${HARBOR_ADMIN_PASSWORD:-Admin123}"

if [ ! -f "$CHART" ]; then
    echo ">> 本地 chart 缺失，下载 $CHART"
    helm repo add harbor https://helm.goharbor.io >/dev/null 2>&1 || true
    helm pull harbor/harbor --version "$VERSION" -d .
fi

echo ">> 创建 namespace 与管理员密码 Secret"
kubectl create namespace "$NS" --dry-run=client -o yaml | kubectl apply -f -
kubectl -n "$NS" create secret generic harbor-admin \
    --from-literal=HARBOR_ADMIN_PASSWORD="$ADMIN_PASSWORD" \
    --dry-run=client -o yaml | kubectl apply -f -

echo ">> 安装 Harbor -> ns/$NS"
helm upgrade --install harbor "./$CHART" \
    -n "$NS" -f values.yaml --wait --timeout 15m

echo ">> 创建 HTTPRoute（harbor.shared.internal）"
kubectl apply -f manifests/

echo "[OK] 入口: http://<node-ip>:30082  admin / $ADMIN_PASSWORD"
