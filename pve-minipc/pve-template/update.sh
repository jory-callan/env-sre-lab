#!/usr/bin/env bash
# =============================================================================
# update.sh - 从现有模板完整克隆, 应用最新基线, 生成新版本模板
#
# 用法: ./update.sh -i 906 -f 903 -n tpl-ubuntu-2404-v2 [-m "说明"]
#
# 流程: qm clone --full 1 -> 启动 (克隆自带 qga, 无需自举)
#       等 QGA -> baseline -> cleanup -> 关机 -> qm template
# =============================================================================
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${DIR}/lib.sh"

VMID="" NAME="" FROM="" NOTE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -i) VMID="${2:-}"; shift 2 ;;
    -n) NAME="${2:-}"; shift 2 ;;
    -f) FROM="${2:-}"; shift 2 ;;
    -m) NOTE="${2:-}"; shift 2 ;;
    *)  die "未知参数: $1" ;;
  esac
done

[[ "${VMID}" =~ ^[0-9]+$ ]] || die "-i <VMID> 必填"
[[ "${FROM}" =~ ^[0-9]+$ ]] || die "-f <基础模板ID> 必填"
[[ -n "${NAME}" ]] || die "-n <模板名> 必填"
assert_vmid_free "${VMID}"
assert_is_template "${FROM}"

log "完整克隆 ${FROM} -> ${VMID}"
qm clone "${FROM}" "${VMID}" --name "${NAME}" --full 1 >/dev/null
qm set "${VMID}" --ciupgrade 0 >/dev/null

log "启动并等待 QGA (克隆自带 qemu-guest-agent)"
qm start "${VMID}" >/dev/null
wait_qga "${VMID}" 120 || die "QGA 10 分钟未就绪"

push_template_files "${VMID}" "${DIR}/files"
build_template "${VMID}" "${NAME}" "${NOTE}"
