#!/usr/bin/env bash
# uninstall.sh -- 卸载 Gitea（会删除 PVC，仓库数据一起丢失）
# FORCE=1 跳过确认
set -euo pipefail
cd "$(dirname "$0")"

NS="infra-gitea"

if [ "${FORCE:-0}" != "1" ]; then
    read -r -p "将删除 release/gitea、ns/$NS 及 PVC 中的仓库数据，继续? [yes/N] " ans
    [ "$ans" = "yes" ] || { echo "已取消"; exit 1; }
fi

helm uninstall gitea -n "$NS" 2>/dev/null || echo ">> release 不存在，跳过"
kubectl delete ns "$NS" --ignore-not-found

echo "[OK] 已卸载，仓库数据已随 PVC 删除。"
