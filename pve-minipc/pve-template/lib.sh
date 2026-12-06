#!/usr/bin/env bash
# =============================================================================
# lib.sh - first.sh / update.sh 共用的宿主侧函数 (在 PVE 宿主机执行)
# 只做编排: 校验、等 QGA、投递文件、guest exec、关机转模板
# =============================================================================
set -euo pipefail

IMAGE="${IMAGE:-/var/lib/vz/template/iso/ubuntu-24.04.5-live-server-cloudimg-amd64.img}"
SNIPPETS_DIR="${SNIPPETS_DIR:-/var/lib/vz/snippets}"

log() { echo "[$(date '+%H:%M:%S')] $*"; }
die() { echo "错误: $*" >&2; exit 1; }

assert_vmid_free() {
  if qm config "$1" >/dev/null 2>&1; then
    die "VMID $1 已存在"
  fi
}

assert_is_template() {
  qm config "$1" | grep -q '^template: 1' || die "VM $1 不是模板"
}

wait_qga() { # wait_qga <vmid> <tries>
  local vmid="$1" n="${2:-120}" i
  for ((i = 1; i <= n; i++)); do
    qm agent "${vmid}" ping >/dev/null 2>&1 && return 0
    sleep 5
  done
  return 1
}

gx() { # gx <vmid> <timeout秒> <bash命令>
  local vmid="$1" t="$2" cmd="$3" out
  out="$(qm guest exec "${vmid}" --timeout "${t}" -- /bin/bash -c "${cmd}")" \
    || { echo "${out}" >&2; die "guest exec 调用失败"; }
  echo "${out}" | grep -q '"exitcode"[[:space:]]*:[[:space:]]*0' \
    || { echo "${out}" >&2; die "guest exec 退出码非 0"; }
}

put_text() { # put_text <vmid> <远端路径> <内容>
  local vmid="$1" path="$2" b64
  b64="$(printf '%s' "$3" | base64 -w0)"
  gx "${vmid}" 60 "mkdir -p '$(dirname "${path}")' && printf '%s' '${b64}' | base64 -d > '${path}'"
}

push_template_files() { # push_template_files <vmid> <files目录>
  local vmid="$1" dir="$2" tar_b64
  tar_b64="$(tar czf - -C "${dir}" baseline.sh 99-template-cloud-init.cfg | base64 -w0)"
  gx "${vmid}" 120 "rm -rf /tmp/tmpl && mkdir -p /tmp/tmpl && printf '%s' '${tar_b64}' | base64 -d | tar xz -C /tmp/tmpl"
}

build_template() { # build_template <vmid> <name> <note>
  local vmid="$1" name="$2" note="$3"

  log "等待 cloud-init 首启完成"
  gx "${vmid}" 900 "cloud-init status --wait >/dev/null 2>&1 || true"

  put_text "${vmid}" /tmp/tmpl/note.txt "${note}"
  put_text "${vmid}" /tmp/tmpl/meta.txt "id=${vmid}
name=${name}"

  log "执行系统基线"
  gx "${vmid}" 1800 "bash /tmp/tmpl/baseline.sh"

  log "清理运行时身份"
  gx "${vmid}" 300 "bash /tmp/tmpl/baseline.sh cleanup"

  log "关机并转为模板"
  qm shutdown "${vmid}" --timeout 120 >/dev/null
  [[ "$(qm status "${vmid}" | awk '{print $2}')" == "stopped" ]] || die "VM 未正常关机"
  qm template "${vmid}"
  qm config "${vmid}" | grep -E '^(name|template|ciupgrade|scsihw|scsi0):'
  log "完成: ${vmid} ${name}"
}
