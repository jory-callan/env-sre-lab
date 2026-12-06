#!/usr/bin/env bash
# =============================================================================
# run.sh - PVE 宿主机优化便捷操作
# 用法: ./run.sh <命令>
#   命令 : ping | harden | storage | tfauth | tmpl | verify
# =============================================================================
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

cmd_name="${1:-}"
die() { echo "错误: $*" >&2; exit 1; }

usage() {
  cat <<EOF
PVE 宿主机优化 (pve-minipc/ansible/pve)

用法: $0 <命令>
  ping     连通性预检
  harden   关闭 swap + sysctl 优化 (幂等)
  storage  local 存储启用 snippets (幂等, 模板构建前置)
  tfauth   创建 Terraform 用户与 API token (幂等)
  tmpl     模板 901 切换 q35 + OVMF + host CPU (幂等)
  verify   复核 swap 与 swappiness 状态

例:
  $0 ping
  $0 harden
  $0 storage
EOF
  exit 1
}

[[ -n "${cmd_name}" ]] || usage

cmd_ping()   { ansible -i inventory.ini pve -m ping; }
cmd_harden() { ansible-playbook -i inventory.ini harden.yml; }
cmd_storage(){ ansible-playbook -i inventory.ini storage.yml; }
cmd_tfauth() { ansible-playbook -i inventory.ini terraform-auth.yml; }
cmd_tmpl()   { ansible-playbook -i inventory.ini template-tune.yml; }
cmd_verify() {
  ansible -i inventory.ini pve -m shell -a \
    'echo "swap: $(swapon --show --noheadings | wc -l) entries"; echo -n "swappiness: "; cat /proc/sys/vm/swappiness; grep -i swap /etc/fstab | grep -v "^#" || true'
}

case "${cmd_name}" in
  ping)    cmd_ping ;;
  harden)  cmd_harden ;;
  storage) cmd_storage ;;
  tfauth)  cmd_tfauth ;;
  tmpl)    cmd_tmpl ;;
  verify)  cmd_verify ;;
  *)      usage ;;
esac
