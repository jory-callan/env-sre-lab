#!/usr/bin/env bash
# install.sh -- 安装 MetalLB（L2 模式，裸机 LoadBalancer）
# 用法: bash install.sh
# 地址池 IP 在 pool.yaml 中维护
set -euo pipefail
cd "$(dirname "$0")"

VERSION="0.16.1"
NS="metallb-system"

# 本地 chart 优先，缺失时从官方仓库拉取
if [ ! -f "metallb-${VERSION}.tgz" ]; then
    echo ">> 本地 chart 缺失，下载 metallb-${VERSION}.tgz"
    helm repo add metallb https://metallb.github.io/metallb >/dev/null 2>&1 || true
    helm pull metallb/metallb --version "$VERSION" -d .
fi

echo ">> 安装 MetalLB -> ns/$NS"
helm upgrade --install metallb "./metallb-${VERSION}.tgz" \
    -n "$NS" --create-namespace -f values.yaml --wait --timeout 5m

echo ">> 创建地址池"
# chart --wait 返回时 webhook 证书可能尚未就绪，失败则重试
ok=0
for i in $(seq 1 30); do
    if kubectl apply -f pool.yaml; then ok=1; break; fi
    echo "   webhook 未就绪，重试 ($i/30)"
    sleep 5
done
[ "$ok" = "1" ] || { echo "[ERR] 地址池创建失败" >&2; exit 1; }

echo "[OK] MetalLB 就绪：kubectl -n $NS get pods"
