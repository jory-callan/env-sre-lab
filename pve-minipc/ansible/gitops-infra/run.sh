#!/usr/bin/env bash
# =============================================================================
# run.sh - 在 shared 节点引导 ArgoCD 并接入 gitops-infra
# 用法: ./run.sh <命令>
#   命令 : ping | preflight | install | verify
# =============================================================================
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

cmd_name="${1:-}"
die() { echo "错误: $*" >&2; exit 1; }

usage() {
  cat <<EOF
ArgoCD 引导 (pve-minipc/ansible/gitops-infra)

用法: $0 <命令>
  ping       连通性预检 (SSH 到 shared)
  preflight  检查前置: k3s/kubectl/helm + Gitea:3000 + zot:20000 + 仓库文件
  install    完整安装 (需先 export GITEA_USER / GITEA_PASSWORD)
  verify     复核 ArgoCD Pod / ApplicationSet / Application 状态

凭据:
  export GITEA_USER=<gitea 用户名>
  export GITEA_PASSWORD=<密码或 token>
  (只从环境变量读取, 不写入任何文件)

例:
  $0 ping
  $0 preflight
  $0 install
  $0 verify
EOF
  exit 1
}

[[ -n "${cmd_name}" ]] || usage

cmd_ping() {
  ansible -i inventory.ini shared -m ping
}

cmd_preflight() {
  echo "=== 前置检查 ==="
  ansible -i inventory.ini shared -m shell -a '
    echo "--- kubectl ---"; kubectl version --client=true 2>&1 | head -4
    echo "--- cluster ---"; kubectl cluster-info 2>&1 | head -3
    echo "--- helm ---"; helm version --short 2>&1 || echo NO_HELM
    echo "--- gitea:3000 ---"; (echo > /dev/tcp/192.168.5.103/3000) 2>/dev/null && echo OPEN || echo CLOSED
    echo "--- zot:20000 ---"; (echo > /dev/tcp/192.168.5.103/20000) 2>/dev/null && echo OPEN || echo CLOSED
  '
  echo "--- 仓库文件 (需本机 curl) ---"
  curl -sS -o /dev/null -w "values.yaml HTTP %{http_code}\n" \
    http://192.168.5.103:3000/pve-minipc/gitops-infra/raw/main/bootstrap/argocd/values.yaml || true
}

cmd_install() {
  [[ -n "${GITEA_USER:-}" ]] || die "请先 export GITEA_USER"
  [[ -n "${GITEA_PASSWORD:-}" ]] || die "请先 export GITEA_PASSWORD"
  ansible-playbook -i inventory.ini install.yml
}

cmd_verify() {
  ansible -i inventory.ini shared -m shell -a '
    export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
    echo "--- ArgoCD pods ---"; kubectl -n infra-argocd get pods -o wide
    echo "--- applicationsets ---"; kubectl -n infra-argocd get applicationsets
    echo "--- applications ---"; kubectl -n infra-argocd get applications
    echo "--- sync 状态 ---"; kubectl -n infra-argocd get applications -o custom-columns="NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status" --no-headers
  '
}

case "${cmd_name}" in
  ping)      cmd_ping ;;
  preflight) cmd_preflight ;;
  install)   cmd_install ;;
  verify)    cmd_verify ;;
  *)         usage ;;
esac
