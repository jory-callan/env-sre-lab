#!/usr/bin/env bash
# install.sh -- 安装 kdebug（HTTP 调试 Pod）
set -euo pipefail
cd "$(dirname "$0")"

NS="app-kdebug"

echo ">> 安装 kdebug -> ns/$NS"
helm upgrade --install kdebug ./chart \
    -n "$NS" --create-namespace -f values.yaml --wait --timeout 10m

echo ">> 创建 HTTP -> HTTPS 跳转"
kubectl apply -f manifests/

echo "[OK] 入口: https://kdebug.demo.internal（依赖 Envoy Gateway）"
echo "     临时调试: http://<node-ip>:30302/ping"
