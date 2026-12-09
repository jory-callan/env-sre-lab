#!/usr/bin/env bash
# 一键安装 Docker；install = 不配镜像源, mirror = 配置 zot 镜像源 (默认)
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

MODE="${1:-mirror}"
case "$MODE" in
  install|mirror)
    if [[ $# -gt 0 ]]; then shift; fi
    exec ansible-playbook -i inventory.ini install.yml -e docker_mode="$MODE" "$@"
    ;;
  *)
    echo "usage: $0 [install|mirror]" >&2
    exit 2
    ;;
esac
