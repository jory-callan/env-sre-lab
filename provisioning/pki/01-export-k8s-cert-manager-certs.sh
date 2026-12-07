#!/usr/bin/env bash
# 从各集群导出实际生效的证书到本目录，作为备份。
# 用法: bash provisioning/pki/export-certs.sh
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KC="${KC:-$HOME/.kube}"

for e in shared dev staging prod; do
  kc="$KC/$e.yaml"
  [[ -f "$kc" ]] || { echo "跳过 $e：缺少 $kc"; continue; }
  echo "导出 $e"
  KUBECONFIG="$kc" kubectl -n cert-manager get secret root-ca-secret \
    -o jsonpath='{.data.tls\.crt}' | base64 -d > "$DIR/root-ca.crt"
  KUBECONFIG="$kc" kubectl -n cert-manager get secret "ca-$e-secret" \
    -o jsonpath='{.data.tls\.crt}' | base64 -d > "$DIR/ca-$e.crt"
  KUBECONFIG="$kc" kubectl -n infra-gateway get secret "$e-wildcard-tls" \
    -o jsonpath='{.data.tls\.crt}' | base64 -d > "$DIR/leaf-$e.internal.crt"
done
echo "完成"
