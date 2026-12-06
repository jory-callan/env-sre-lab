#!/usr/bin/env bash
# =============================================================================
# run.sh - LB VM (192.168.5.251) 便捷操作
# 用法: ./run.sh <命令>
#   命令 : ping | install | verify
# =============================================================================
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

cmd_name="${1:-}"
die() { echo "错误: $*" >&2; exit 1; }

usage() {
  cat <<EOF
LB VM 优化 + HAProxy (pve-minipc/ansible/lb)
主 IP: 192.168.5.251 (VMID 100)

用法: $0 <命令>
  ping     连通性预检
  install  基础优化 + 安装/部署 HAProxy (幂等)
  verify   复核 HAProxy 状态与监听端口

例:
  $0 ping
  $0 install
  $0 verify
EOF
  exit 1
}

[[ -n "${cmd_name}" ]] || usage

cmd_ping()   { ansible -i inventory.ini lb -m ping; }
cmd_install() { ansible-playbook -i inventory.ini install.yml; }
cmd_verify() {
  ansible -i inventory.ini lb -m shell -a \
    'echo "--- VIP ---"; ip -4 addr show | grep "192.168.5.25"; echo "--- haproxy ---"; systemctl is-active haproxy; ss -tlnp | grep -E ":80 |:443 |:8404 " || true; echo -n "swappiness: "; cat /proc/sys/vm/swappiness'
}

case "${cmd_name}" in
  ping)    cmd_ping ;;
  install) cmd_install ;;
  verify)  cmd_verify ;;
  *)       usage ;;
esac
