#!/usr/bin/env bash
# install.sh -- 安装 Argo CD（server.insecure + NodePort 30800）
# 默认密码在 ns/infra-argocd 的 secret/argocd-initial-admin-secret
set -euo pipefail
cd "$(dirname "$0")"

VERSION="10.11.1"
NS="infra-argocd"
CHART="argo-cd-${VERSION}.tgz"

if [ ! -f "$CHART" ]; then
    echo ">> 本地 chart 缺失，下载 $CHART"
    helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
    helm pull argo/argo-cd --version "$VERSION" -d .
fi

echo ">> 安装 Argo CD -> ns/$NS"
helm upgrade --install argocd "./$CHART" \
    -n "$NS" --create-namespace -f values.yaml --wait --timeout 10m

echo ">> 创建 HTTPRoute（argocd.shared.internal）"
kubectl apply -f manifests/

echo "[OK] 入口: http://<node-ip>:30800  或  http://argocd.shared.internal"
echo "     初始密码: kubectl -n $NS get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d"
