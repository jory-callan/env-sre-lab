#!/usr/bin/env bash
# =============================================================================
# run.sh - 4 环境单节点 k3s 集群便捷操作
# 用法: ./run.sh <env> <命令>
#   env  : shared | dev | staging | prod | all(4 台并行)
#   命令 : ping | install | kubeconfig | verify | all
# kubeconfig 独立落地 ~/.kube/<env>.yaml, 4 集群互不覆盖
# =============================================================================
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

# ENVS="shared dev staging prod"
ENVS="shared prod"
env_name="${1:-}"
cmd_name="${2:-}"

die() { echo "错误: $*" >&2; exit 1; }

usage() {
  cat <<EOF
4 环境单节点 k3s 集群操作 (pve-minipc/ansible/k3s)

用法: $0 <env> <命令>
  env : ${ENVS} | all (4 台并行, forks=4)

命令:
  ping        ansible 连通性预检
  install     装/修复 k3s 集群 (单节点 master), 幂等可重跑
  kubeconfig  拉 kubeconfig 到 ~/.kube/<env>.yaml (context 重命名为 env)
  verify      用 ~/.kube/<env>.yaml 验证节点和系统 pod
  all         ping + install + kubeconfig + verify

例:
  $0 all all         # 4 个集群并行安装
  $0 shared install  # 只装/修复单个集群
  $0 dev verify      # 只验证单个集群
EOF
  exit 1
}

[[ -n "${env_name}" && -n "${cmd_name}" ]] || usage
[[ " ${ENVS} all " == *" ${env_name} "* ]] || die "未知环境 ${env_name}, 可选: ${ENVS} all"

if [[ "${env_name}" == "all" ]]; then
  inv_file="inventories/all.ini"
else
  inv_file="inventories/${env_name}.ini"
fi
[[ -f "${inv_file}" ]] || die "inventory 不存在: ${inv_file}"

cmd_ping()    { ansible -i "${inv_file}" all -m ping; }
cmd_install() { ansible-playbook -i "${inv_file}" install.yml; }
cmd_kubeconfig() { ansible-playbook -i "${inv_file}" fetch-kubeconfig.yml; }
cmd_verify() {
  local targets="${ENVS}"
  [[ "${env_name}" == "all" ]] || targets="${env_name}"
  for e in ${targets}; do
    local kc="${HOME}/.kube/${e}.yaml"
    [[ -f "${kc}" ]] || die "kubeconfig 不存在: ${kc}, 先跑 $0 ${e} kubeconfig"
    echo "===== ${e} ====="
    KUBECONFIG="${kc}" kubectl get nodes -o wide
    KUBECONFIG="${kc}" kubectl get pods -A
    echo
  done
}
cmd_all() {
  cmd_ping
  cmd_install
  cmd_kubeconfig
  cmd_verify
}

case "${cmd_name}" in
  ping)       cmd_ping ;;
  install)    cmd_install ;;
  kubeconfig) cmd_kubeconfig ;;
  verify)     cmd_verify ;;
  all)        cmd_all ;;
  *)          usage ;;
esac
