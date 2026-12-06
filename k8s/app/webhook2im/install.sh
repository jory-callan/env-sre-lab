#!/usr/bin/env bash
# install.sh -- 安装 webhook2im（Webhook -> IM 转发）
set -euo pipefail
cd "$(dirname "$0")"

NS="app-webhook2im"

echo ">> 安装 webhook2im -> ns/$NS"
helm upgrade --install webhook2im ./chart \
    -n "$NS" --create-namespace -f values.yaml --wait --timeout 10m

echo ">> 创建 HTTP -> HTTPS 跳转"
kubectl apply -f manifests/

echo "[OK] 入口: https://webhook2im.demo.internal（依赖 Envoy Gateway）"
