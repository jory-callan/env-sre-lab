#!/usr/bin/env bash
# =============================================================================
# first.sh - 从官方 Ubuntu cloud qcow2 无 GUI 创建并制作首个模板
#
# 用法: ./first.sh -i 900 -n tpl-ubuntu-2404 [-m "说明"]
#
# 流程: qm create + importdisk + 60G + virtio-scsi-single(iothread,discard) + cloud-init
#       首启 cloud-init 装 qemu-guest-agent (aliyun 源)
#       等 QGA -> baseline -> cleanup -> 关机 -> qm template
# VM 内动作走 qm guest exec, 不需要 SSH
# =============================================================================
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${DIR}/lib.sh"

VMID="" NAME="" NOTE=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    -i) VMID="${2:-}"; shift 2 ;;
    -n) NAME="${2:-}"; shift 2 ;;
    -m) NOTE="${2:-}"; shift 2 ;;
    *)  die "未知参数: $1" ;;
  esac
done

[[ "${VMID}" =~ ^[0-9]+$ ]] || die "-i <VMID> 必填"
[[ -n "${NAME}" ]] || die "-n <模板名> 必填"
[[ -f "${IMAGE}" ]] || die "cloud image 不存在: ${IMAGE}"
assert_vmid_free "${VMID}"

log "创建 VM ${VMID} 并导入 cloud image"
qm create "${VMID}" --name "${NAME}" --memory 8192 --cores 4 \
  --net0 virtio,bridge=vmbr0 --scsihw virtio-scsi-single >/dev/null
qm importdisk "${VMID}" "${IMAGE}" local-lvm >/dev/null
qm set "${VMID}" --scsi0 "local-lvm:vm-${VMID}-disk-0,discard=on,iothread=1" --boot order=scsi0 \
  --ide2 local-lvm:cloudinit --serial0 socket --vga serial0 \
  --agent enabled=1 \
  --ipconfig0 ip=dhcp --ciupgrade 0 >/dev/null
qm resize "${VMID}" scsi0 60G >/dev/null

log "写入 cloud-init 用户数据 (首启装 qemu-guest-agent)"
mkdir -p "${SNIPPETS_DIR}"
cat > "${SNIPPETS_DIR}/tpl-${VMID}-user.yaml" <<'EOF'
#cloud-config
package_upgrade: false
apt_preserve_sources_list: true
ssh_pwauth: true
disable_root: false

# 首启 root 密码 hash, 对应明文 root (openssl passwd -6 -salt labroot123 root)。
chpasswd:
  list: |
    root:$6$labroot123$gTP3GFOoP7YEVnNFF/pLg3Vu.JeWVSlXYgDm/5pZy0pjJNrIM7lkj3LGWw0LUR23XQlNISWab3Pt4UTa6xlpl0
  expire: false

package_update: true
apt:
  primary:
    - arches: [default]
      uri: http://mirrors.aliyun.com/ubuntu
packages:
  - qemu-guest-agent
runcmd:
  - systemctl enable --now qemu-guest-agent
EOF
qm set "${VMID}" --cicustom "user=local:snippets/tpl-${VMID}-user.yaml" >/dev/null

log "启动并等待 QGA"
qm start "${VMID}" >/dev/null
wait_qga "${VMID}" 240 || die "QGA 20 分钟未就绪"

# 首启用户数据只服务本次开机; 否则会随模板被所有克隆继承, 每次首启重复装包
log "清除首启 cloud-init 用户数据引用"
qm set "${VMID}" --delete cicustom >/dev/null 2>&1 || true
rm -f "${SNIPPETS_DIR}/tpl-${VMID}-user.yaml"

push_template_files "${VMID}" "${DIR}/files"
build_template "${VMID}" "${NAME}" "${NOTE}"
