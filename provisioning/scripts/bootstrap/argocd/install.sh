#!/usr/bin/env bash
# ArgoCD 自身引导（命令式例外 #1）。幂等：重复执行等价于 helm upgrade。
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
CTX="${KUBE_CONTEXT:-vm-shared}"
NS="${ARGOCD_NAMESPACE:-infra-argocd}"

helm upgrade --install argocd "$DIR/argo-cd-10.11.1.tgz" \
  -n "$NS" --create-namespace \
  --kube-context "$CTX" \
  -f "$DIR/values.yaml" \
  --wait --timeout 10m
