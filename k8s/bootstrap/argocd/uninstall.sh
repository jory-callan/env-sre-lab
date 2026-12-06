#!/usr/bin/env bash
# uninstall.sh -- 卸载 Argo CD
# FORCE=1 跳过确认
set -euo pipefail
cd "$(dirname "$0")"

NS="infra-argocd"

if [ "${FORCE:-0}" != "1" ]; then
    read -r -p "将删除 release/argocd 与 ns/$NS（含所有 Application），继续? [yes/N] " ans
    [ "$ans" = "yes" ] || { echo "已取消"; exit 1; }
fi

# 先清掉 Application，避免 finalizer 级联删除到子资源
kubectl -n "$NS" get applications --no-headers 2>/dev/null | awk '{print $1}' | while read -r app; do
    kubectl -n "$NS" patch application "$app" --type merge -p '{"metadata":{"finalizers":null}}' >/dev/null 2>&1 || true
    kubectl -n "$NS" delete application "$app" --cascade=orphan --ignore-not-found
done || true

helm uninstall argocd -n "$NS" 2>/dev/null || echo ">> release 不存在，跳过"
kubectl delete ns "$NS" --ignore-not-found

echo "[OK] 已卸载。CRD（applications.argoproj.io 等）保留。"
