#!/usr/bin/env bash
# install.sh -- 安装 Gitea（PostgreSQL + Valkey），NodePort 30080 / 30022
set -euo pipefail
cd "$(dirname "$0")"

VERSION="12.7.0"
NS="infra-gitea"
CHART="gitea-${VERSION}.tgz"

if [ ! -f "$CHART" ]; then
    echo ">> 本地 chart 缺失，下载 $CHART"
    helm repo add gitea-charts https://dl.gitea.com/charts >/dev/null 2>&1 || true
    helm pull gitea-charts/gitea --version "$VERSION" -d .
fi

echo ">> 安装 Gitea -> ns/$NS"
helm upgrade --install gitea "./$CHART" \
    -n "$NS" --create-namespace -f values.yaml --wait --timeout 10m

echo ">> 创建 HTTPRoute（gitea.shared.internal）"
kubectl apply -f manifests/

echo "[OK] 入口: http://<node-ip>:30080  账号 admin / admin123"
echo "     SSH: ssh -p 30022 git@<node-ip>"
