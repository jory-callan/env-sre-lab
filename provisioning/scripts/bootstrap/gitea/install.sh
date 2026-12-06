#!/usr/bin/env bash
# Gitea 引导（新增命令式例外）。先于 ArgoCD 安装，作为仓库宿主。
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
CTX="${KUBE_CONTEXT:-vm-shared}"
NS="${GITEA_NAMESPACE:-infra-gitea}"

helm upgrade --install gitea "$DIR/gitea-12.7.0.tgz" \
  -n "$NS" --create-namespace \
  --kube-context "$CTX" \
  -f "$DIR/values.yaml" \
  --wait --timeout 10m
